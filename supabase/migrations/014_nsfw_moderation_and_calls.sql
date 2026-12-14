-- Migration 014: Group NSFW Filter Lock, Universal NSFW Blur Metadata,
-- Admin Message Deletion, Per-User "Delete for Me", and Reliable Call End State.

-- 1. Group NSFW filter toggle (blocks NSFW images when ON; blurred everywhere when OFF)
ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS nsfw_filter_enabled boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.set_group_nsfw_filter(
  p_conv_id uuid,
  p_enabled boolean
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_admin(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Only group admins can change NSFW filter settings';
  END IF;

  UPDATE public.conversations
  SET nsfw_filter_enabled = p_enabled,
      updated_at = now()
  WHERE id = p_conv_id AND is_group = true;

  RETURN p_enabled;
END;
$$;

REVOKE ALL ON FUNCTION public.set_group_nsfw_filter(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_group_nsfw_filter(uuid, boolean) TO authenticated;

-- 2. Group moderator/admin deletion flag & RPC ("Bu mesaj bir yönetici tarafından silindi")
ALTER TABLE public.messages
  ADD COLUMN IF NOT EXISTS deleted_by_admin boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.protect_message_immutable_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.sender_id IS DISTINCT FROM OLD.sender_id
       OR NEW.epoch IS DISTINCT FROM OLD.epoch
       OR NEW.message_type IS DISTINCT FROM OLD.message_type
       OR NEW.reply_to_id IS DISTINCT FROM OLD.reply_to_id
       OR NEW.deleted_by_admin IS DISTINCT FROM OLD.deleted_by_admin
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Immutable message metadata cannot be modified';
    END IF;
    IF OLD.is_deleted THEN
      RAISE EXCEPTION 'Deleted messages cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_delete_message(p_message_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_conv_id uuid;
  v_sender_id uuid;
  v_msg_type text;
  v_is_deleted boolean;
  v_is_group boolean;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT m.conversation_id, m.sender_id, m.message_type, m.is_deleted, c.is_group
  INTO v_conv_id, v_sender_id, v_msg_type, v_is_deleted, v_is_group
  FROM public.messages m
  JOIN public.conversations c ON c.id = m.conversation_id
  WHERE m.id = p_message_id;

  IF v_conv_id IS NULL THEN
    RAISE EXCEPTION 'Message not found';
  END IF;

  IF NOT COALESCE(v_is_group, false)
     OR NOT public.is_conversation_admin(v_conv_id, v_me) THEN
    RAISE EXCEPTION 'Only group admins can delete other members'' messages';
  END IF;

  IF v_msg_type IN ('system', 'call') OR COALESCE(v_is_deleted, false) THEN
    RAISE EXCEPTION 'Message cannot be deleted';
  END IF;

  UPDATE public.messages
  SET is_deleted = true,
      deleted_by_admin = (v_sender_id <> v_me),
      edited_at = now()
  WHERE id = p_message_id;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_delete_message(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_delete_message(uuid) TO authenticated;

-- 3. Per-user "Delete for Me" hidden messages table
CREATE TABLE IF NOT EXISTS public.message_hidden_for_users (
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  hidden_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, message_id)
);

CREATE INDEX IF NOT EXISTS idx_message_hidden_user_conv
  ON public.message_hidden_for_users (user_id, conversation_id);

ALTER TABLE public.message_hidden_for_users ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "hidden_select_own" ON public.message_hidden_for_users;
CREATE POLICY "hidden_select_own" ON public.message_hidden_for_users
  FOR SELECT TO authenticated
  USING ((select auth.uid()) = user_id);

DROP POLICY IF EXISTS "hidden_insert_own" ON public.message_hidden_for_users;
CREATE POLICY "hidden_insert_own" ON public.message_hidden_for_users
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = user_id
    AND public.is_conversation_member(conversation_id)
  );

DROP POLICY IF EXISTS "hidden_delete_own" ON public.message_hidden_for_users;
CREATE POLICY "hidden_delete_own" ON public.message_hidden_for_users
  FOR DELETE TO authenticated
  USING ((select auth.uid()) = user_id);

GRANT SELECT, INSERT, DELETE ON public.message_hidden_for_users TO authenticated;
GRANT SELECT ON public.message_hidden_for_users TO service_role;

-- 4. End call cleanly when one party hangs up (1-on-1 or last pair in group)
CREATE OR REPLACE FUNCTION public.leave_call(
  p_call_id uuid,
  p_final_status text DEFAULT 'ended'
)
RETURNS public.call_logs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_row public.call_logs;
  v_remaining uuid[];
  v_safe_status text;
  v_is_group boolean;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  v_safe_status := CASE
    WHEN p_final_status IN ('ended', 'missed', 'declined') THEN p_final_status
    ELSE 'ended'
  END;

  SELECT * INTO v_row FROM public.call_logs WHERE id = p_call_id;
  IF v_row.id IS NULL THEN
    RETURN NULL;
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT is_group INTO v_is_group
  FROM public.conversations
  WHERE id = v_row.conversation_id;

  v_remaining := array_remove(v_row.participant_ids, v_me);

  IF COALESCE(array_length(v_remaining, 1), 0) = 0
     OR (v_row.status = 'ringing' AND v_row.initiator_id = v_me)
     OR (
       v_row.status = 'active'
       AND COALESCE(array_length(v_remaining, 1), 0) <= 1
       AND (
         NOT COALESCE(v_is_group, false)
         OR COALESCE(array_length(v_row.participant_ids, 1), 0) >= 2
       )
     ) THEN
    UPDATE public.call_logs
    SET participant_ids = '{}'::uuid[],
        status = v_safe_status,
        ended_at = now()
    WHERE id = p_call_id
    RETURNING * INTO v_row;

    DELETE FROM public.call_signals WHERE call_id = p_call_id;
  ELSE
    UPDATE public.call_logs
    SET participant_ids = v_remaining
    WHERE id = p_call_id
    RETURNING * INTO v_row;
  END IF;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.leave_call(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.leave_call(uuid, text) TO authenticated;
