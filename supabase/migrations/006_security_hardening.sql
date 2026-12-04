-- Migration 006: Comprehensive Security Hardening (v1.0.6)
-- Run this script once in your Supabase SQL Editor before releasing v1.0.6.

-- 1. Remove unauthenticated vault_salt lookup RPC and replace with owner-only RPC
REVOKE EXECUTE ON FUNCTION public.get_vault_salt(text) FROM anon, authenticated;
DROP FUNCTION IF EXISTS public.get_vault_salt(text);

CREATE OR REPLACE FUNCTION public.get_my_vault_salt()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT vault_salt
  FROM public.profiles
  WHERE id = auth.uid()
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_my_vault_salt() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_vault_salt() TO authenticated;

-- 2. Protect profiles.device_id and profiles.vault_salt from cross-user reads
--    and prevent tampering with immutable identity/device fields.
REVOKE SELECT, UPDATE, DELETE ON public.profiles FROM authenticated;
GRANT SELECT (
  id,
  username,
  display_name,
  bio,
  avatar_color,
  avatar_url,
  identity_dh_pub,
  identity_sign_pub,
  last_seen_at,
  created_at
) ON public.profiles TO authenticated;
GRANT UPDATE (
  display_name,
  bio,
  avatar_color,
  avatar_url,
  vault_salt,
  last_seen_at
) ON public.profiles TO authenticated;

DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;
CREATE POLICY "profiles_insert_own" ON public.profiles
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = id
    AND char_length(trim(COALESCE(device_id, ''))) >= 8
  );

CREATE OR REPLACE FUNCTION public.protect_profile_immutable_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.username IS DISTINCT FROM OLD.username
       OR NEW.device_id IS DISTINCT FROM OLD.device_id
       OR NEW.identity_dh_pub IS DISTINCT FROM OLD.identity_dh_pub
       OR NEW.identity_sign_pub IS DISTINCT FROM OLD.identity_sign_pub
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Immutable profile fields cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_profile_immutable_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_immutable_fields
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_profile_immutable_fields();

-- 3. Prevent self-promotion to admin in conversation_members & prevent adding
--    3rd parties into 1-to-1 DM conversations.
DROP POLICY IF EXISTS "members_insert_admin" ON public.conversation_members;
CREATE POLICY "members_insert_admin" ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (
    public.is_conversation_admin(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.conversations c
      WHERE c.id = conversation_id
        AND c.is_group = true
    )
  );

CREATE OR REPLACE FUNCTION public.protect_conversation_member_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_is_group boolean;
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.joined_at IS DISTINCT FROM OLD.joined_at THEN
      RAISE EXCEPTION 'Membership identity fields cannot be modified';
    END IF;

    IF NEW.role IS DISTINCT FROM OLD.role THEN
      SELECT is_group INTO v_is_group
      FROM public.conversations
      WHERE id = OLD.conversation_id;

      IF NOT COALESCE(v_is_group, false)
         OR NOT public.is_conversation_admin(OLD.conversation_id, auth.uid()) THEN
        RAISE EXCEPTION 'Only group admins can change member roles';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_conversation_member_fields ON public.conversation_members;
CREATE TRIGGER trg_protect_conversation_member_fields
  BEFORE UPDATE ON public.conversation_members
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_conversation_member_fields();

-- 4. Restrict epoch rotation to conversation admins only
CREATE OR REPLACE FUNCTION public.bump_conversation_epoch(p_conv_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_new_epoch integer;
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_admin(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Only admins can rotate conversation epoch';
  END IF;

  UPDATE public.conversations
  SET current_epoch = current_epoch + 1,
      updated_at = now()
  WHERE id = p_conv_id
  RETURNING current_epoch INTO v_new_epoch;

  IF v_new_epoch IS NULL THEN
    RAISE EXCEPTION 'Conversation not found';
  END IF;

  RETURN v_new_epoch;
END;
$$;

-- 5. Make key envelopes immutable and enforce recipient membership
DROP POLICY IF EXISTS "envelopes_update_member" ON public.conversation_key_envelopes;
REVOKE UPDATE, DELETE ON public.conversation_key_envelopes FROM authenticated;

DROP POLICY IF EXISTS "envelopes_insert_member" ON public.conversation_key_envelopes;
CREATE POLICY "envelopes_insert_member" ON public.conversation_key_envelopes
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND public.is_conversation_member(conversation_id, recipient_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND (
      public.is_conversation_admin(conversation_id)
      OR epoch = 1
    )
  );

-- 6. Prevent tampering with immutable message metadata or modifying deleted messages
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

DROP TRIGGER IF EXISTS trg_protect_message_immutable_fields ON public.messages;
CREATE TRIGGER trg_protect_message_immutable_fields
  BEFORE UPDATE ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_message_immutable_fields();

-- 7. Harden call_logs & call_signals RLS and state-transition RPCs
DROP POLICY IF EXISTS "calls_insert_member" ON public.call_logs;
CREATE POLICY "calls_insert_member" ON public.call_logs
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = initiator_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND status = 'ringing'
    AND participant_ids = ARRAY[auth.uid()]
  );

DROP POLICY IF EXISTS "calls_update_member" ON public.call_logs;
REVOKE UPDATE, DELETE ON public.call_logs FROM authenticated;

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

  v_remaining := array_remove(v_row.participant_ids, v_me);

  IF COALESCE(array_length(v_remaining, 1), 0) = 0
     OR (v_row.status = 'ringing' AND v_row.initiator_id = v_me) THEN
    UPDATE public.call_logs
    SET participant_ids = v_remaining,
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

CREATE OR REPLACE FUNCTION public.decline_call(p_call_id uuid)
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
    RETURN NULL;
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF v_row.status = 'ringing' AND COALESCE(array_length(v_row.participant_ids, 1), 0) <= 1 THEN
    UPDATE public.call_logs
    SET status = 'declined',
        ended_at = now()
    WHERE id = p_call_id
    RETURNING * INTO v_row;

    DELETE FROM public.call_signals WHERE call_id = p_call_id;
  END IF;

  RETURN v_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.decline_call(uuid) TO authenticated;

DROP POLICY IF EXISTS "call_signals_insert_member" ON public.call_signals;
CREATE POLICY "call_signals_insert_member" ON public.call_signals
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.call_logs cl
      WHERE cl.id = call_id
        AND cl.conversation_id = call_signals.conversation_id
        AND cl.status IN ('ringing', 'active')
    )
  );

DROP POLICY IF EXISTS "call_signals_delete_member" ON public.call_signals;
CREATE POLICY "call_signals_delete_member" ON public.call_signals
  FOR DELETE TO authenticated
  USING (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
  );

-- 8. Validate peer/member inputs in DM & group creation RPCs
CREATE OR REPLACE FUNCTION public.create_or_get_dm(p_peer_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_existing uuid;
  v_conv_id uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_peer_id IS NULL OR p_peer_id = v_me THEN
    RAISE EXCEPTION 'Invalid peer user';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_peer_id) THEN
    RAISE EXCEPTION 'Peer user not found';
  END IF;

  SELECT c.id INTO v_existing
  FROM public.conversations c
  JOIN public.conversation_members m1 ON m1.conversation_id = c.id AND m1.user_id = v_me
  JOIN public.conversation_members m2 ON m2.conversation_id = c.id AND m2.user_id = p_peer_id
  WHERE c.is_group = false
  LIMIT 1;

  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  INSERT INTO public.conversations (is_group, created_by)
  VALUES (false, v_me)
  RETURNING id INTO v_conv_id;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES
    (v_conv_id, v_me, 'admin'),
    (v_conv_id, p_peer_id, 'admin');

  RETURN v_conv_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_group_conversation(
  p_title text,
  p_member_ids uuid[],
  p_description text DEFAULT '',
  p_avatar_color text DEFAULT '#007AFF'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_conv_id uuid;
  v_uid uuid;
  v_clean_title text := trim(COALESCE(p_title, ''));
  v_clean_desc text := trim(COALESCE(p_description, ''));
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF char_length(v_clean_title) < 1 OR char_length(v_clean_title) > 80 THEN
    RAISE EXCEPTION 'Group title must be between 1 and 80 characters';
  END IF;
  IF char_length(v_clean_desc) > 300 THEN
    RAISE EXCEPTION 'Group description cannot exceed 300 characters';
  END IF;
  IF COALESCE(array_length(p_member_ids, 1), 0) > 100 THEN
    RAISE EXCEPTION 'Too many initial group members';
  END IF;

  INSERT INTO public.conversations (is_group, title, description, avatar_color, created_by)
  VALUES (true, v_clean_title, v_clean_desc, COALESCE(p_avatar_color, '#007AFF'), v_me)
  RETURNING id INTO v_conv_id;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (v_conv_id, v_me, 'admin')
  ON CONFLICT DO NOTHING;

  IF p_member_ids IS NOT NULL THEN
    FOREACH v_uid IN ARRAY p_member_ids LOOP
      IF v_uid IS NOT NULL AND v_uid <> v_me
         AND EXISTS (SELECT 1 FROM public.profiles WHERE id = v_uid) THEN
        INSERT INTO public.conversation_members (conversation_id, user_id, role)
        VALUES (v_conv_id, v_uid, 'member')
        ON CONFLICT DO NOTHING;
      END IF;
    END LOOP;
  END IF;

  RETURN v_conv_id;
END;
$$;

-- 9. Prevent restricted (muted/banned) members from uploading encrypted media
DROP POLICY IF EXISTS "encrypted_media_insert" ON storage.objects;
CREATE POLICY "encrypted_media_insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'encrypted-media'
    AND split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_conversation_member(split_part(name, '/', 1)::uuid)
    AND NOT public.is_user_restricted_in_conversation(split_part(name, '/', 1)::uuid)
  );
