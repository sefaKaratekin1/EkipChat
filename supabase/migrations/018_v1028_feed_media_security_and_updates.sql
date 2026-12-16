-- Migration 018: v1.0.28 Security Hardening, NSFW Removal, feed-media Storage & Release Push Trigger

-- 1. Tighten privacy on helper RPCs: prevent third parties from probing user blocks or Close Friends via RPC
CREATE OR REPLACE FUNCTION public.is_blocked_between(
  p_user_a uuid,
  p_user_b uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
    WHEN (select auth.uid()) IS NOT NULL
      AND (select auth.uid()) <> p_user_a
      AND (select auth.uid()) <> p_user_b
    THEN false
    ELSE COALESCE(
      (
        SELECT true
        FROM public.user_blocks b
        WHERE (b.blocker_id = p_user_a AND b.blocked_id = p_user_b)
           OR (b.blocker_id = p_user_b AND b.blocked_id = p_user_a)
        LIMIT 1
      ),
      false
    )
  END;
$$;

REVOKE ALL ON FUNCTION public.is_blocked_between(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_blocked_between(uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.can_view_feed_post(
  p_author_id uuid,
  p_visibility text,
  p_viewer_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
    WHEN (select auth.uid()) IS NOT NULL AND p_viewer_id IS DISTINCT FROM (select auth.uid()) THEN false
    WHEN p_viewer_id IS NULL THEN false
    WHEN p_viewer_id = p_author_id THEN true
    WHEN public.is_blocked_between(p_viewer_id, p_author_id) THEN false
    WHEN p_visibility = 'public' THEN true
    WHEN p_visibility = 'followers' THEN (
      EXISTS (
        SELECT 1
        FROM public.user_follows f
        WHERE f.follower_id = p_viewer_id
          AND f.following_id = p_author_id
      )
      OR EXISTS (
        SELECT 1
        FROM public.close_friends cf
        WHERE cf.owner_id = p_author_id
          AND cf.friend_id = p_viewer_id
      )
    )
    WHEN p_visibility = 'close_friends' THEN EXISTS (
      SELECT 1
      FROM public.close_friends cf
      WHERE cf.owner_id = p_author_id
        AND cf.friend_id = p_viewer_id
    )
    ELSE false
  END;
$$;

REVOKE ALL ON FUNCTION public.can_view_feed_post(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid) TO authenticated;

-- 2. Drop deprecated NSFW toggle RPC
DROP FUNCTION IF EXISTS public.set_group_nsfw_filter(uuid, boolean);

-- 3. Revoke anonymous execution on authenticated-only SECURITY DEFINER RPCs
REVOKE ALL ON FUNCTION public.bump_conversation_epoch(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bump_conversation_epoch(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.clear_member_moderation(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clear_member_moderation(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.create_group_conversation(text, uuid[], text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_group_conversation(text, uuid[], text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.create_or_get_dm(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_or_get_dm(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.decline_call(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.decline_call(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.join_call(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_call(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.record_profanity_violation(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_profanity_violation(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.set_group_profanity_filter(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_group_profanity_filter(uuid, boolean) TO authenticated;

REVOKE ALL ON FUNCTION public.is_conversation_admin(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_conversation_admin(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.is_conversation_member(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_conversation_member(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.is_dm_blocked(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_dm_blocked(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.is_user_restricted_in_conversation(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_user_restricted_in_conversation(uuid, uuid) TO authenticated;

-- 4. Private fallback bucket for encrypted Feed photos (Edge Function service_role access only)
INSERT INTO storage.buckets (id, name, public, file_size_limit)
VALUES ('feed-media', 'feed-media', false, 15728640)
ON CONFLICT (id) DO NOTHING;

-- 5. Enable Supabase Realtime on app_releases for instant in-app update notifications
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'app_releases'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.app_releases;
  END IF;
END $$;

-- 6. Trigger Android FCM push on new app_releases INSERT by cloning the live webhook header config safely
DO $$
DECLARE
  v_def text;
  v_new_def text;
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE tgrelid = 'public.app_releases'::regclass
      AND tgname = 'android-push-releases'
      AND NOT tgisinternal
  ) THEN
    SELECT pg_get_triggerdef(oid)
      INTO v_def
    FROM pg_trigger
    WHERE tgrelid = 'public.messages'::regclass
      AND tgname = 'android-push-messages'
      AND NOT tgisinternal
    LIMIT 1;

    IF v_def IS NOT NULL THEN
      v_new_def := replace(v_def, '"android-push-messages"', '"android-push-releases"');
      v_new_def := replace(v_new_def, 'ON public.messages', 'ON public.app_releases');
      EXECUTE v_new_def;
    END IF;
  END IF;
END $$;
