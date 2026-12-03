-- Migration 005: Group Admin Profanity Filter + Escalating Mute/Ban Moderation
-- Run this in your Supabase SQL Editor.

ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS profanity_filter_enabled boolean NOT NULL DEFAULT false;

CREATE TABLE IF NOT EXISTS public.group_moderation_states (
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  violation_count integer NOT NULL DEFAULT 0,
  muted_until timestamptz,
  banned_until timestamptz,
  last_violation_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (conversation_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_moderation_conv_user
  ON public.group_moderation_states (conversation_id, user_id);

ALTER TABLE public.group_moderation_states ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "moderation_select_member" ON public.group_moderation_states;
CREATE POLICY "moderation_select_member" ON public.group_moderation_states
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversation_id));

GRANT SELECT ON public.group_moderation_states TO authenticated;

-- Server-side restriction check used in messages RLS
CREATE OR REPLACE FUNCTION public.is_user_restricted_in_conversation(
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
    FROM public.group_moderation_states gms
    WHERE gms.conversation_id = p_conv_id
      AND gms.user_id = p_user_id
      AND (
        (gms.muted_until IS NOT NULL AND gms.muted_until > now())
        OR (gms.banned_until IS NOT NULL AND gms.banned_until > now())
      )
  );
$$;

-- Enforce mute/ban directly in Postgres RLS for messages
DROP POLICY IF EXISTS "messages_insert_member" ON public.messages;
CREATE POLICY "messages_insert_member" ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

DROP POLICY IF EXISTS "messages_update_sender" ON public.messages;
CREATE POLICY "messages_update_sender" ON public.messages
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  )
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

-- Only group admins can enable/disable the profanity filter
CREATE OR REPLACE FUNCTION public.set_group_profanity_filter(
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
    RAISE EXCEPTION 'Only group admins can change profanity filter settings';
  END IF;

  UPDATE public.conversations
  SET profanity_filter_enabled = p_enabled,
      updated_at = now()
  WHERE id = p_conv_id AND is_group = true;

  RETURN p_enabled;
END;
$$;

-- Escalating penalty ladder starting at 1 hour and increasing on repeated offenses:
-- 1st violation: Warning (message hashtagged)
-- 2nd violation: 1 hour mute
-- 3rd violation: 3 hours mute
-- 4th violation: 1 hour temporary ban
-- 5th violation: 6 hours temporary ban
-- 6th violation: 24 hours temporary ban
-- 7th+ violation: 72 hours (3 days) temporary ban
CREATE OR REPLACE FUNCTION public.record_profanity_violation(p_conv_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_filter_on boolean;
  v_is_group boolean;
  v_is_admin boolean;
  v_count integer;
  v_muted_until timestamptz := NULL;
  v_banned_until timestamptz := NULL;
  v_action text := 'warn';
  v_duration_minutes integer := 0;
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_member(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT is_group, profanity_filter_enabled
  INTO v_is_group, v_filter_on
  FROM public.conversations
  WHERE id = p_conv_id;

  IF NOT COALESCE(v_is_group, false) OR NOT COALESCE(v_filter_on, false) THEN
    RETURN jsonb_build_object(
      'violation_count', 0,
      'action', 'none',
      'duration_minutes', 0
    );
  END IF;

  v_is_admin := public.is_conversation_admin(p_conv_id, v_me);
  IF v_is_admin THEN
    -- Group admin messages are hashtagged when filter is on, without locking admin out
    RETURN jsonb_build_object(
      'violation_count', 0,
      'action', 'admin_filtered',
      'duration_minutes', 0
    );
  END IF;

  INSERT INTO public.group_moderation_states (conversation_id, user_id, violation_count, last_violation_at, updated_at)
  VALUES (p_conv_id, v_me, 1, now(), now())
  ON CONFLICT (conversation_id, user_id)
  DO UPDATE SET
    violation_count = public.group_moderation_states.violation_count + 1,
    last_violation_at = now(),
    updated_at = now()
  RETURNING violation_count INTO v_count;

  IF v_count = 1 THEN
    v_action := 'warn';
    v_duration_minutes := 0;
  ELSIF v_count = 2 THEN
    v_action := 'mute';
    v_duration_minutes := 60; -- 1 hour
    v_muted_until := now() + interval '1 hour';
  ELSIF v_count = 3 THEN
    v_action := 'mute';
    v_duration_minutes := 180; -- 3 hours
    v_muted_until := now() + interval '3 hours';
  ELSIF v_count = 4 THEN
    v_action := 'ban';
    v_duration_minutes := 60; -- 1 hour ban
    v_banned_until := now() + interval '1 hour';
  ELSIF v_count = 5 THEN
    v_action := 'ban';
    v_duration_minutes := 360; -- 6 hours ban
    v_banned_until := now() + interval '6 hours';
  ELSIF v_count = 6 THEN
    v_action := 'ban';
    v_duration_minutes := 1440; -- 24 hours ban
    v_banned_until := now() + interval '24 hours';
  ELSE
    v_action := 'ban';
    v_duration_minutes := 4320; -- 72 hours ban
    v_banned_until := now() + interval '72 hours';
  END IF;

  UPDATE public.group_moderation_states
  SET muted_until = COALESCE(v_muted_until, muted_until),
      banned_until = COALESCE(v_banned_until, banned_until),
      updated_at = now()
  WHERE conversation_id = p_conv_id AND user_id = v_me;

  RETURN jsonb_build_object(
    'violation_count', v_count,
    'action', v_action,
    'duration_minutes', v_duration_minutes,
    'muted_until', v_muted_until,
    'banned_until', v_banned_until
  );
END;
$$;

-- Admin can clear a member's mute/ban and reset violation count
CREATE OR REPLACE FUNCTION public.clear_member_moderation(
  p_conv_id uuid,
  p_target_user_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_admin(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Only group admins can lift restrictions';
  END IF;

  UPDATE public.group_moderation_states
  SET violation_count = 0,
      muted_until = NULL,
      banned_until = NULL,
      updated_at = now()
  WHERE conversation_id = p_conv_id AND user_id = p_target_user_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.set_group_profanity_filter(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_profanity_violation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.clear_member_moderation(uuid, uuid) TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'group_moderation_states'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.group_moderation_states;
  END IF;
END $$;
