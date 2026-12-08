-- Migration 009: User Blocking (Server-Enforced + Realtime)
-- Run this script once in your Supabase SQL Editor.

CREATE TABLE IF NOT EXISTS public.user_blocks (
  blocker_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  blocked_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);

CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked
  ON public.user_blocks (blocked_id, blocker_id);

ALTER TABLE public.user_blocks REPLICA IDENTITY FULL;
ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "user_blocks_select_participant" ON public.user_blocks;
CREATE POLICY "user_blocks_select_participant" ON public.user_blocks
  FOR SELECT TO authenticated
  USING (auth.uid() = blocker_id OR auth.uid() = blocked_id);

DROP POLICY IF EXISTS "user_blocks_insert_own" ON public.user_blocks;
CREATE POLICY "user_blocks_insert_own" ON public.user_blocks
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = blocker_id AND blocker_id <> blocked_id);

DROP POLICY IF EXISTS "user_blocks_delete_own" ON public.user_blocks;
CREATE POLICY "user_blocks_delete_own" ON public.user_blocks
  FOR DELETE TO authenticated
  USING (auth.uid() = blocker_id);

GRANT SELECT, INSERT, DELETE ON public.user_blocks TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'user_blocks'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.user_blocks;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.is_dm_blocked(
  p_conv_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.conversations c
    JOIN public.conversation_members cm
      ON cm.conversation_id = c.id AND cm.user_id <> p_user_id
    JOIN public.user_blocks ub
      ON (ub.blocker_id = p_user_id AND ub.blocked_id = cm.user_id)
      OR (ub.blocker_id = cm.user_id AND ub.blocked_id = p_user_id)
    WHERE c.id = p_conv_id
      AND c.is_group = false
  );
$$;

-- Enforce DM block on messages
DROP POLICY IF EXISTS "messages_insert_member" ON public.messages;
CREATE POLICY "messages_insert_member" ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

DROP POLICY IF EXISTS "messages_update_sender" ON public.messages;
CREATE POLICY "messages_update_sender" ON public.messages
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  )
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

-- Enforce DM block on message reactions
DROP POLICY IF EXISTS "reactions_insert_member" ON public.message_reactions;
CREATE POLICY "reactions_insert_member" ON public.message_reactions
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.messages m
      WHERE m.id = message_id
        AND m.conversation_id = message_reactions.conversation_id
        AND NOT m.is_deleted
        AND m.message_type NOT IN ('system', 'call')
    )
  );

DROP POLICY IF EXISTS "reactions_update_own" ON public.message_reactions;
CREATE POLICY "reactions_update_own" ON public.message_reactions
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  )
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

DROP POLICY IF EXISTS "reactions_delete_own" ON public.message_reactions;
CREATE POLICY "reactions_delete_own" ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

-- Enforce DM block on calls & call signals
DROP POLICY IF EXISTS "calls_insert_member" ON public.call_logs;
CREATE POLICY "calls_insert_member" ON public.call_logs
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = initiator_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
    AND status = 'ringing'
    AND participant_ids = ARRAY[auth.uid()]
  );

CREATE OR REPLACE FUNCTION public.join_call(p_call_id uuid)
RETURNS public.call_logs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_row public.call_logs;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_row FROM public.call_logs WHERE id = p_call_id;
  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'Call not found';
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF public.is_user_restricted_in_conversation(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Restricted users cannot join calls';
  END IF;
  IF public.is_dm_blocked(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Call blocked between users';
  END IF;
  IF v_row.status IN ('ended', 'missed', 'declined') THEN
    RAISE EXCEPTION 'Call has already ended';
  END IF;
  IF NOT (v_me = ANY(v_row.participant_ids))
     AND COALESCE(array_length(v_row.participant_ids, 1), 0) >= 10 THEN
    RAISE EXCEPTION 'Call participant limit reached';
  END IF;

  UPDATE public.call_logs
  SET status = CASE WHEN status = 'ringing' THEN 'active' ELSE status END,
      participant_ids = CASE
        WHEN v_me = ANY(participant_ids) THEN participant_ids
        ELSE array_append(participant_ids, v_me)
      END
  WHERE id = p_call_id
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

DROP POLICY IF EXISTS "call_signals_insert_member" ON public.call_signals;
CREATE POLICY "call_signals_insert_member" ON public.call_signals
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.call_logs cl
      WHERE cl.id = call_id
        AND cl.conversation_id = call_signals.conversation_id
        AND cl.status IN ('ringing', 'active')
    )
  );

-- Enforce DM block on encrypted media uploads
DROP POLICY IF EXISTS "encrypted_media_insert" ON storage.objects;
CREATE POLICY "encrypted_media_insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'encrypted-media'
    AND split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_conversation_member(split_part(name, '/', 1)::uuid)
    AND NOT public.is_user_restricted_in_conversation(split_part(name, '/', 1)::uuid)
    AND NOT public.is_dm_blocked(split_part(name, '/', 1)::uuid)
  );
