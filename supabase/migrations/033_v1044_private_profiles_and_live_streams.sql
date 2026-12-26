-- Migration 033: v1.0.44 Private/Public Profiles (Follow Requests + Connections) & Live Streaming
-- Adds profiles.is_private, follow_requests, privacy-aware feed/profile RPCs,
-- live_streams, live_stream_viewers, live_stream_signals, live_stream_messages, and push hooks.

-- ============================================================================
-- 1. PRIVATE / PUBLIC PROFILES & FOLLOW REQUESTS
-- ============================================================================

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS is_private boolean NOT NULL DEFAULT false;

GRANT SELECT (is_private), UPDATE (is_private) ON public.profiles TO authenticated;

CREATE TABLE IF NOT EXISTS public.follow_requests (
  requester_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  target_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (requester_id, target_id),
  CHECK (requester_id <> target_id)
);

CREATE INDEX IF NOT EXISTS idx_follow_requests_target_created
  ON public.follow_requests (target_id, created_at DESC);

ALTER TABLE public.follow_requests ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "follow_requests_select_own" ON public.follow_requests;
CREATE POLICY "follow_requests_select_own" ON public.follow_requests
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) = requester_id
    OR (select auth.uid()) = target_id
  );

DROP POLICY IF EXISTS "follow_requests_insert_own" ON public.follow_requests;
CREATE POLICY "follow_requests_insert_own" ON public.follow_requests
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = requester_id
    AND requester_id <> target_id
    AND NOT public.is_blocked_between((select auth.uid()), target_id)
  );

DROP POLICY IF EXISTS "follow_requests_delete_own_or_target" ON public.follow_requests;
CREATE POLICY "follow_requests_delete_own_or_target" ON public.follow_requests
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = requester_id
    OR (select auth.uid()) = target_id
  );

GRANT SELECT, INSERT, DELETE ON public.follow_requests TO authenticated;
GRANT SELECT ON public.follow_requests TO service_role;

-- Tighten direct INSERT on user_follows so private profiles require accepted request via RPC
DROP POLICY IF EXISTS "follows_insert_own" ON public.user_follows;
CREATE POLICY "follows_insert_own" ON public.user_follows
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = follower_id
    AND follower_id <> following_id
    AND NOT public.is_blocked_between((select auth.uid()), following_id)
    AND EXISTS (
      SELECT 1
      FROM public.profiles p
      WHERE p.id = following_id
        AND COALESCE(p.is_private, false) = false
    )
  );

-- Update 5-arg can_view_feed_post to respect author's is_private flag
CREATE OR REPLACE FUNCTION public.can_view_feed_post(
  p_author_id uuid,
  p_visibility text,
  p_viewer_id uuid,
  p_school_scope text,
  p_school_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT CASE
    WHEN (select auth.uid()) IS NOT NULL AND p_viewer_id IS DISTINCT FROM (select auth.uid()) THEN false
    WHEN p_viewer_id IS NULL THEN false
    WHEN p_viewer_id = p_author_id THEN true
    WHEN public.is_blocked_between(p_viewer_id, p_author_id) THEN false
    WHEN COALESCE(p_school_scope, 'all') = 'school'
      AND NOT public.is_moderator(p_viewer_id)
      AND NOT EXISTS (
        SELECT 1
        FROM public.profiles vp
        WHERE vp.id = p_viewer_id
          AND vp.school_code IS NOT NULL
          AND vp.school_code = p_school_code
      )
    THEN false
    -- Private profile gate: non-followers/non-close-friends/non-mods cannot view any post
    WHEN EXISTS (
      SELECT 1
      FROM public.profiles ap
      WHERE ap.id = p_author_id
        AND COALESCE(ap.is_private, false) = true
    )
      AND NOT public.is_moderator(p_viewer_id)
      AND NOT EXISTS (
        SELECT 1
        FROM public.user_follows f
        WHERE f.follower_id = p_viewer_id
          AND f.following_id = p_author_id
      )
      AND NOT EXISTS (
        SELECT 1
        FROM public.close_friends cf
        WHERE cf.owner_id = p_author_id
          AND cf.friend_id = p_viewer_id
      )
    THEN false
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

REVOKE ALL ON FUNCTION public.can_view_feed_post(uuid, text, uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid, text, text) TO authenticated;

-- RPC: follow a public user or send a follow request to a private user
CREATE OR REPLACE FUNCTION public.follow_or_request_user(p_target_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_target_private boolean;
  v_actor_name text;
  v_inserted boolean := false;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;
  IF p_target_id IS NULL OR p_target_id = v_me THEN
    RAISE EXCEPTION 'Geçersiz kullanıcı.';
  END IF;
  IF public.is_blocked_between(v_me, p_target_id) THEN
    RAISE EXCEPTION 'Bu kullanıcı takip edilemiyor.' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(is_private, false)
    INTO v_target_private
  FROM public.profiles
  WHERE id = p_target_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kullanıcı bulunamadı.';
  END IF;

  -- Already following
  IF EXISTS (
    SELECT 1 FROM public.user_follows
    WHERE follower_id = v_me AND following_id = p_target_id
  ) THEN
    RETURN jsonb_build_object('status', 'following');
  END IF;

  IF v_target_private THEN
    INSERT INTO public.follow_requests (requester_id, target_id)
    VALUES (v_me, p_target_id)
    ON CONFLICT (requester_id, target_id) DO NOTHING;
    v_inserted := FOUND;

    IF v_inserted THEN
      SELECT COALESCE(NULLIF(trim(display_name), ''), '@' || username, 'Bir kullanıcı')
        INTO v_actor_name
      FROM public.profiles
      WHERE id = v_me;

      INSERT INTO public.user_notifications (
        recipient_id, actor_id, notif_type, title, body
      ) VALUES (
        p_target_id,
        v_me,
        'follow_request',
        'EkipChat',
        COALESCE(v_actor_name, 'Bir kullanıcı') || ' sizi takip etmek istiyor'
      );
    END IF;

    RETURN jsonb_build_object('status', 'requested');
  ELSE
    INSERT INTO public.user_follows (follower_id, following_id)
    VALUES (v_me, p_target_id)
    ON CONFLICT (follower_id, following_id) DO NOTHING;

    DELETE FROM public.follow_requests
    WHERE requester_id = v_me AND target_id = p_target_id;

    RETURN jsonb_build_object('status', 'following');
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.follow_or_request_user(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.follow_or_request_user(uuid) TO authenticated;

-- RPC: unfollow or cancel a pending follow request
CREATE OR REPLACE FUNCTION public.unfollow_or_cancel_request(p_target_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.user_follows
  WHERE follower_id = v_me AND following_id = p_target_id;

  DELETE FROM public.follow_requests
  WHERE requester_id = v_me AND target_id = p_target_id;

  RETURN jsonb_build_object('status', 'none');
END;
$$;

REVOKE ALL ON FUNCTION public.unfollow_or_cancel_request(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.unfollow_or_cancel_request(uuid) TO authenticated;

-- RPC: accept or reject an incoming follow request
CREATE OR REPLACE FUNCTION public.respond_follow_request(
  p_requester_id uuid,
  p_accept boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_my_name text;
  v_existed boolean := false;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.follow_requests
  WHERE requester_id = p_requester_id
    AND target_id = v_me;
  v_existed := FOUND;

  IF p_accept AND v_existed AND NOT public.is_blocked_between(v_me, p_requester_id) THEN
    INSERT INTO public.user_follows (follower_id, following_id)
    VALUES (p_requester_id, v_me)
    ON CONFLICT (follower_id, following_id) DO NOTHING;

    SELECT COALESCE(NULLIF(trim(display_name), ''), '@' || username, 'Bir kullanıcı')
      INTO v_my_name
    FROM public.profiles
    WHERE id = v_me;

    INSERT INTO public.user_notifications (
      recipient_id, actor_id, notif_type, title, body
    ) VALUES (
      p_requester_id,
      v_me,
      'follow_accepted',
      'EkipChat',
      COALESCE(v_my_name, 'Bir kullanıcı') || ' takip isteğinizi kabul etti'
    );

    RETURN jsonb_build_object('status', 'accepted');
  END IF;

  RETURN jsonb_build_object('status', 'rejected');
END;
$$;

REVOKE ALL ON FUNCTION public.respond_follow_request(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.respond_follow_request(uuid, boolean) TO authenticated;

-- RPC: toggle private/public account; auto-accepts pending requests when switching to public
CREATE OR REPLACE FUNCTION public.set_account_privacy(p_is_private boolean)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_my_name text;
  v_req record;
  v_accepted integer := 0;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.profiles
  SET is_private = COALESCE(p_is_private, false)
  WHERE id = v_me;

  IF COALESCE(p_is_private, false) = false THEN
    SELECT COALESCE(NULLIF(trim(display_name), ''), '@' || username, 'Bir kullanıcı')
      INTO v_my_name
    FROM public.profiles
    WHERE id = v_me;

    FOR v_req IN
      SELECT fr.requester_id
      FROM public.follow_requests fr
      WHERE fr.target_id = v_me
    LOOP
      IF NOT public.is_blocked_between(v_me, v_req.requester_id) THEN
        INSERT INTO public.user_follows (follower_id, following_id)
        VALUES (v_req.requester_id, v_me)
        ON CONFLICT (follower_id, following_id) DO NOTHING;

        IF FOUND THEN
          v_accepted := v_accepted + 1;
          INSERT INTO public.user_notifications (
            recipient_id, actor_id, notif_type, title, body
          ) VALUES (
            v_req.requester_id,
            v_me,
            'follow_accepted',
            'EkipChat',
            COALESCE(v_my_name, 'Bir kullanıcı') || ' takip isteğinizi kabul etti'
          );
        END IF;
      END IF;
    END LOOP;

    DELETE FROM public.follow_requests
    WHERE target_id = v_me;
  END IF;

  RETURN jsonb_build_object(
    'is_private', COALESCE(p_is_private, false),
    'accepted_count', v_accepted
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_account_privacy(boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_account_privacy(boolean) TO authenticated;

-- Update get_profile_social_stats with privacy fields & follow request status
CREATE OR REPLACE FUNCTION public.get_profile_social_stats(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_is_private boolean := false;
  v_can_view boolean := false;
  v_is_requested boolean := false;
  v_pending_count integer := 0;
  v_posts integer := 0;
  v_followers integer := 0;
  v_following integer := 0;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(p.is_private, false)
    INTO v_is_private
  FROM public.profiles p
  WHERE p.id = p_user_id;

  v_can_view := (
    v_me = p_user_id
    OR NOT v_is_private
    OR public.is_moderator(v_me)
    OR EXISTS (
      SELECT 1 FROM public.user_follows f
      WHERE f.follower_id = v_me AND f.following_id = p_user_id
    )
    OR EXISTS (
      SELECT 1 FROM public.close_friends cf
      WHERE cf.owner_id = p_user_id AND cf.friend_id = v_me
    )
  );

  IF v_me = p_user_id THEN
    SELECT count(*)::int
      INTO v_pending_count
    FROM public.follow_requests fr
    WHERE fr.target_id = v_me;
  ELSE
    SELECT EXISTS (
      SELECT 1 FROM public.follow_requests fr
      WHERE fr.requester_id = v_me AND fr.target_id = p_user_id
    )
      INTO v_is_requested;
  END IF;

  SELECT count(*)::int
    INTO v_posts
  FROM public.feed_posts p
  WHERE p.author_id = p_user_id
    AND (
      (p.moderation_status = 'under_review' AND (v_me = p.author_id OR public.is_moderator(v_me)))
      OR (
        p.moderation_status <> 'under_review'
        AND public.can_view_feed_post(p.author_id, p.visibility, v_me, p.school_scope, p.school_code)
      )
    );

  SELECT count(*)::int
    INTO v_followers
  FROM public.user_follows f
  WHERE f.following_id = p_user_id;

  SELECT count(*)::int
    INTO v_following
  FROM public.user_follows f
  WHERE f.follower_id = p_user_id;

  RETURN jsonb_build_object(
    'post_count', v_posts,
    'follower_count', v_followers,
    'following_count', v_following,
    'is_private', v_is_private,
    'can_view_content', v_can_view,
    'is_requested', v_is_requested,
    'pending_request_count', v_pending_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_profile_social_stats(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_profile_social_stats(uuid) TO authenticated;

-- RPC: fetch real followers / following lists respecting account privacy (never exposes close_friends)
CREATE OR REPLACE FUNCTION public.get_profile_connections(
  p_user_id uuid,
  p_kind text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_kind text := lower(trim(COALESCE(p_kind, '')));
  v_is_private boolean := false;
  v_can_view boolean := false;
  v_result jsonb := '[]'::jsonb;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  IF v_kind NOT IN ('followers', 'following') THEN
    RAISE EXCEPTION 'Geçersiz liste türü.';
  END IF;

  SELECT COALESCE(p.is_private, false)
    INTO v_is_private
  FROM public.profiles p
  WHERE p.id = p_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kullanıcı bulunamadı.';
  END IF;

  v_can_view := (
    v_me = p_user_id
    OR NOT v_is_private
    OR public.is_moderator(v_me)
    OR EXISTS (
      SELECT 1 FROM public.user_follows f
      WHERE f.follower_id = v_me AND f.following_id = p_user_id
    )
    OR EXISTS (
      SELECT 1 FROM public.close_friends cf
      WHERE cf.owner_id = p_user_id AND cf.friend_id = v_me
    )
  );

  IF NOT v_can_view THEN
    RAISE EXCEPTION 'Bu hesap gizli.' USING ERRCODE = '42501';
  END IF;

  IF v_kind = 'followers' THEN
    SELECT COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', p.id,
          'username', p.username,
          'display_name', p.display_name,
          'bio', p.bio,
          'avatar_color', p.avatar_color,
          'avatar_url', p.avatar_url,
          'member_number', p.member_number,
          'is_moderator', p.is_moderator,
          'school_code', p.school_code,
          'is_private', COALESCE(p.is_private, false),
          'identity_dh_pub', p.identity_dh_pub,
          'identity_sign_pub', p.identity_sign_pub,
          'last_seen_at', p.last_seen_at
        )
        ORDER BY f.created_at DESC
      ),
      '[]'::jsonb
    )
      INTO v_result
    FROM public.user_follows f
    JOIN public.profiles p ON p.id = f.follower_id
    WHERE f.following_id = p_user_id
      AND NOT public.is_blocked_between(v_me, p.id);
  ELSE
    SELECT COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', p.id,
          'username', p.username,
          'display_name', p.display_name,
          'bio', p.bio,
          'avatar_color', p.avatar_color,
          'avatar_url', p.avatar_url,
          'member_number', p.member_number,
          'is_moderator', p.is_moderator,
          'school_code', p.school_code,
          'is_private', COALESCE(p.is_private, false),
          'identity_dh_pub', p.identity_dh_pub,
          'identity_sign_pub', p.identity_sign_pub,
          'last_seen_at', p.last_seen_at
        )
        ORDER BY f.created_at DESC
      ),
      '[]'::jsonb
    )
      INTO v_result
    FROM public.user_follows f
    JOIN public.profiles p ON p.id = f.following_id
    WHERE f.follower_id = p_user_id
      AND NOT public.is_blocked_between(v_me, p.id);
  END IF;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_profile_connections(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_profile_connections(uuid, text) TO authenticated;

-- ============================================================================
-- 2. LIVE STREAMING TABLES, HELPERS, RLS, REALTIME & RPCS
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.live_streams (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  host_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  title text NOT NULL DEFAULT '' CHECK (char_length(title) <= 120),
  visibility text NOT NULL DEFAULT 'followers' CHECK (visibility IN ('public', 'followers')),
  school_scope text NOT NULL DEFAULT 'all' CHECK (school_scope IN ('all', 'school')),
  school_code text,
  status text NOT NULL DEFAULT 'live' CHECK (status IN ('live', 'ended')),
  viewer_count integer NOT NULL DEFAULT 0 CHECK (viewer_count >= 0),
  started_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz
);

CREATE INDEX IF NOT EXISTS idx_live_streams_status_started
  ON public.live_streams (status, started_at DESC);

CREATE INDEX IF NOT EXISTS idx_live_streams_host_status
  ON public.live_streams (host_id, status);

CREATE OR REPLACE FUNCTION public.can_view_live_stream(
  p_host_id uuid,
  p_visibility text,
  p_school_scope text,
  p_school_code text,
  p_viewer_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT CASE
    WHEN p_viewer_id IS NULL THEN false
    WHEN p_viewer_id = p_host_id THEN true
    WHEN public.is_moderator(p_viewer_id) THEN true
    WHEN public.is_blocked_between(p_viewer_id, p_host_id) THEN false
    WHEN COALESCE(p_school_scope, 'all') = 'school'
      AND NOT EXISTS (
        SELECT 1
        FROM public.profiles vp
        WHERE vp.id = p_viewer_id
          AND vp.school_code IS NOT NULL
          AND vp.school_code = p_school_code
      )
    THEN false
    WHEN EXISTS (
      SELECT 1
      FROM public.profiles hp
      WHERE hp.id = p_host_id
        AND COALESCE(hp.is_private, false) = true
    )
      AND NOT EXISTS (
        SELECT 1
        FROM public.user_follows f
        WHERE f.follower_id = p_viewer_id
          AND f.following_id = p_host_id
      )
      AND NOT EXISTS (
        SELECT 1
        FROM public.close_friends cf
        WHERE cf.owner_id = p_host_id
          AND cf.friend_id = p_viewer_id
      )
    THEN false
    WHEN p_visibility = 'followers' THEN (
      EXISTS (
        SELECT 1
        FROM public.user_follows f
        WHERE f.follower_id = p_viewer_id
          AND f.following_id = p_host_id
      )
      OR EXISTS (
        SELECT 1
        FROM public.close_friends cf
        WHERE cf.owner_id = p_host_id
          AND cf.friend_id = p_viewer_id
      )
    )
    WHEN p_visibility = 'public' THEN true
    ELSE false
  END;
$$;

REVOKE ALL ON FUNCTION public.can_view_live_stream(uuid, text, text, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_view_live_stream(uuid, text, text, text, uuid) TO authenticated;

ALTER TABLE public.live_streams ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "live_streams_select_visible" ON public.live_streams;
CREATE POLICY "live_streams_select_visible" ON public.live_streams
  FOR SELECT TO authenticated
  USING (
    public.can_view_live_stream(
      host_id,
      visibility,
      school_scope,
      school_code,
      (select auth.uid())
    )
  );

DROP POLICY IF EXISTS "live_streams_insert_own" ON public.live_streams;
CREATE POLICY "live_streams_insert_own" ON public.live_streams
  FOR INSERT TO authenticated
  WITH CHECK ((select auth.uid()) = host_id);

DROP POLICY IF EXISTS "live_streams_update_host_or_mod" ON public.live_streams;
CREATE POLICY "live_streams_update_host_or_mod" ON public.live_streams
  FOR UPDATE TO authenticated
  USING (
    (select auth.uid()) = host_id
    OR public.is_moderator((select auth.uid()))
  )
  WITH CHECK (
    (select auth.uid()) = host_id
    OR public.is_moderator((select auth.uid()))
  );

GRANT SELECT, INSERT, UPDATE ON public.live_streams TO authenticated;
GRANT SELECT ON public.live_streams TO service_role;

-- Viewers table
CREATE TABLE IF NOT EXISTS public.live_stream_viewers (
  stream_id uuid NOT NULL REFERENCES public.live_streams(id) ON DELETE CASCADE,
  viewer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  joined_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  left_at timestamptz,
  PRIMARY KEY (stream_id, viewer_id)
);

CREATE INDEX IF NOT EXISTS idx_live_stream_viewers_active
  ON public.live_stream_viewers (stream_id, joined_at DESC)
  WHERE left_at IS NULL;

ALTER TABLE public.live_stream_viewers REPLICA IDENTITY FULL;
ALTER TABLE public.live_stream_viewers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "live_stream_viewers_select" ON public.live_stream_viewers;
CREATE POLICY "live_stream_viewers_select" ON public.live_stream_viewers
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) = viewer_id
    OR public.is_moderator((select auth.uid()))
    OR EXISTS (
      SELECT 1
      FROM public.live_streams s
      WHERE s.id = live_stream_viewers.stream_id
        AND s.host_id = (select auth.uid())
    )
  );

DROP POLICY IF EXISTS "live_stream_viewers_insert_own" ON public.live_stream_viewers;
CREATE POLICY "live_stream_viewers_insert_own" ON public.live_stream_viewers
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = viewer_id
    AND EXISTS (
      SELECT 1
      FROM public.live_streams s
      WHERE s.id = live_stream_viewers.stream_id
        AND s.status = 'live'
        AND public.can_view_live_stream(
          s.host_id, s.visibility, s.school_scope, s.school_code, (select auth.uid())
        )
    )
  );

DROP POLICY IF EXISTS "live_stream_viewers_update_own" ON public.live_stream_viewers;
CREATE POLICY "live_stream_viewers_update_own" ON public.live_stream_viewers
  FOR UPDATE TO authenticated
  USING ((select auth.uid()) = viewer_id)
  WITH CHECK ((select auth.uid()) = viewer_id);

DROP POLICY IF EXISTS "live_stream_viewers_delete_own_or_host" ON public.live_stream_viewers;
CREATE POLICY "live_stream_viewers_delete_own_or_host" ON public.live_stream_viewers
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = viewer_id
    OR EXISTS (
      SELECT 1
      FROM public.live_streams s
      WHERE s.id = live_stream_viewers.stream_id
        AND s.host_id = (select auth.uid())
    )
  );

GRANT SELECT, INSERT, UPDATE, DELETE ON public.live_stream_viewers TO authenticated;

-- Sync live_streams.viewer_count whenever viewer rows change
CREATE OR REPLACE FUNCTION public.sync_live_stream_viewer_count()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_stream_id uuid := COALESCE(NEW.stream_id, OLD.stream_id);
  v_host_id uuid;
  v_cnt integer := 0;
BEGIN
  SELECT host_id INTO v_host_id
  FROM public.live_streams
  WHERE id = v_stream_id;

  IF v_host_id IS NULL THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT count(*)::int
    INTO v_cnt
  FROM public.live_stream_viewers v
  WHERE v.stream_id = v_stream_id
    AND v.left_at IS NULL
    AND v.viewer_id <> v_host_id;

  UPDATE public.live_streams
  SET viewer_count = v_cnt
  WHERE id = v_stream_id;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_live_stream_viewers_sync_count ON public.live_stream_viewers;
CREATE TRIGGER trg_live_stream_viewers_sync_count
  AFTER INSERT OR UPDATE OR DELETE ON public.live_stream_viewers
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_live_stream_viewer_count();

-- Ephemeral WebRTC signaling table for 1-to-N live streaming
CREATE TABLE IF NOT EXISTS public.live_stream_signals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  stream_id uuid NOT NULL REFERENCES public.live_streams(id) ON DELETE CASCADE,
  from_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  to_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  signal_type text NOT NULL CHECK (signal_type IN ('viewer_ready', 'offer', 'answer', 'ice', 'bye')),
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_live_stream_signals_lookup
  ON public.live_stream_signals (stream_id, to_user_id, created_at ASC);

ALTER TABLE public.live_stream_signals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "live_stream_signals_select_party" ON public.live_stream_signals;
CREATE POLICY "live_stream_signals_select_party" ON public.live_stream_signals
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) = to_user_id
    OR (select auth.uid()) = from_user_id
  );

DROP POLICY IF EXISTS "live_stream_signals_insert_party" ON public.live_stream_signals;
CREATE POLICY "live_stream_signals_insert_party" ON public.live_stream_signals
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = from_user_id
    AND from_user_id <> to_user_id
    AND EXISTS (
      SELECT 1
      FROM public.live_streams s
      WHERE s.id = live_stream_signals.stream_id
        AND s.status = 'live'
        AND (
          s.host_id = (select auth.uid())
          OR (
            s.host_id = to_user_id
            AND public.can_view_live_stream(
              s.host_id, s.visibility, s.school_scope, s.school_code, (select auth.uid())
            )
          )
        )
    )
  );

DROP POLICY IF EXISTS "live_stream_signals_delete_party" ON public.live_stream_signals;
CREATE POLICY "live_stream_signals_delete_party" ON public.live_stream_signals
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = to_user_id
    OR (select auth.uid()) = from_user_id
  );

GRANT SELECT, INSERT, DELETE ON public.live_stream_signals TO authenticated;

-- Live chat messages table
CREATE TABLE IF NOT EXISTS public.live_stream_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  stream_id uuid NOT NULL REFERENCES public.live_streams(id) ON DELETE CASCADE,
  author_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  body text NOT NULL CHECK (char_length(trim(body)) BETWEEN 1 AND 300),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_live_stream_messages_stream_created
  ON public.live_stream_messages (stream_id, created_at DESC);

ALTER TABLE public.live_stream_messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "live_stream_messages_select_visible" ON public.live_stream_messages;
CREATE POLICY "live_stream_messages_select_visible" ON public.live_stream_messages
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.live_streams s
      WHERE s.id = live_stream_messages.stream_id
        AND public.can_view_live_stream(
          s.host_id, s.visibility, s.school_scope, s.school_code, (select auth.uid())
        )
    )
  );

DROP POLICY IF EXISTS "live_stream_messages_insert_visible" ON public.live_stream_messages;
CREATE POLICY "live_stream_messages_insert_visible" ON public.live_stream_messages
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = author_id
    AND EXISTS (
      SELECT 1
      FROM public.live_streams s
      WHERE s.id = live_stream_messages.stream_id
        AND s.status = 'live'
        AND public.can_view_live_stream(
          s.host_id, s.visibility, s.school_scope, s.school_code, (select auth.uid())
        )
    )
  );

GRANT SELECT, INSERT ON public.live_stream_messages TO authenticated;

DROP TRIGGER IF EXISTS trg_live_stream_messages_clean_text ON public.live_stream_messages;
CREATE TRIGGER trg_live_stream_messages_clean_text
  BEFORE INSERT OR UPDATE OF body ON public.live_stream_messages
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_clean_feed_text();

-- RPC: start a live stream and notify all eligible followers via user_notifications
CREATE OR REPLACE FUNCTION public.start_live_stream(
  p_title text DEFAULT '',
  p_visibility text DEFAULT 'followers',
  p_school_scope text DEFAULT 'all'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_clean_title text := left(trim(COALESCE(p_title, '')), 120);
  v_visibility text := CASE WHEN lower(trim(COALESCE(p_visibility, ''))) = 'public' THEN 'public' ELSE 'followers' END;
  v_scope text := CASE WHEN lower(trim(COALESCE(p_school_scope, ''))) = 'school' THEN 'school' ELSE 'all' END;
  v_school_code text := NULL;
  v_host_name text;
  v_blocked_reason text;
  v_stream public.live_streams%ROWTYPE;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  IF v_clean_title <> '' THEN
    v_blocked_reason := public.check_blocked_feed_text(v_clean_title);
    IF v_blocked_reason IS NOT NULL THEN
      RAISE EXCEPTION '%', v_blocked_reason USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  SELECT COALESCE(NULLIF(trim(display_name), ''), '@' || username, 'Bir kullanıcı'),
         NULLIF(lower(trim(COALESCE(school_code, ''))), '')
    INTO v_host_name, v_school_code
  FROM public.profiles
  WHERE id = v_me;

  IF v_scope = 'school' AND v_school_code IS NULL THEN
    RAISE EXCEPTION 'Okulum kapsamında yayın başlatmak için önce okulunuzu seçmelisiniz.';
  END IF;

  IF v_scope <> 'school' THEN
    v_school_code := NULL;
  END IF;

  -- Close any stale active stream owned by this user
  UPDATE public.live_streams
  SET status = 'ended',
      ended_at = now(),
      viewer_count = 0
  WHERE host_id = v_me
    AND status = 'live';

  INSERT INTO public.live_streams (
    host_id,
    title,
    visibility,
    school_scope,
    school_code,
    status,
    viewer_count
  ) VALUES (
    v_me,
    v_clean_title,
    v_visibility,
    v_scope,
    v_school_code,
    'live',
    0
  )
  RETURNING * INTO v_stream;

  -- Notify followers immediately via user_notifications (delivers in-app + closed-app push)
  INSERT INTO public.user_notifications (
    recipient_id,
    actor_id,
    notif_type,
    title,
    body
  )
  SELECT DISTINCT
    f.follower_id,
    v_me,
    'live_started',
    'EkipChat',
    COALESCE(v_host_name, 'Bir kullanıcı') || ' canlı yayın başlattı'
  FROM public.user_follows f
  JOIN public.profiles fp ON fp.id = f.follower_id
  WHERE f.following_id = v_me
    AND f.follower_id <> v_me
    AND NOT public.is_blocked_between(v_me, f.follower_id)
    AND (
      v_scope <> 'school'
      OR public.is_moderator(f.follower_id)
      OR (fp.school_code IS NOT NULL AND lower(trim(fp.school_code)) = v_school_code)
    );

  RETURN to_jsonb(v_stream);
END;
$$;

REVOKE ALL ON FUNCTION public.start_live_stream(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.start_live_stream(text, text, text) TO authenticated;

-- RPC: end a live stream (host or moderator)
CREATE OR REPLACE FUNCTION public.end_live_stream(p_stream_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_host_id uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  SELECT host_id INTO v_host_id
  FROM public.live_streams
  WHERE id = p_stream_id;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  IF v_host_id <> v_me AND NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Bu yayını sonlandırma yetkiniz yok.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.live_streams
  SET status = 'ended',
      ended_at = now(),
      viewer_count = 0
  WHERE id = p_stream_id;

  UPDATE public.live_stream_viewers
  SET left_at = now()
  WHERE stream_id = p_stream_id
    AND left_at IS NULL;

  DELETE FROM public.live_stream_signals
  WHERE stream_id = p_stream_id;
END;
$$;

REVOKE ALL ON FUNCTION public.end_live_stream(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.end_live_stream(uuid) TO authenticated;

-- RPC: join a live stream
CREATE OR REPLACE FUNCTION public.join_live_stream(p_stream_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_stream public.live_streams%ROWTYPE;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_stream
  FROM public.live_streams
  WHERE id = p_stream_id;

  IF NOT FOUND OR v_stream.status <> 'live' THEN
    RAISE EXCEPTION 'Bu canlı yayın sona ermiş veya bulunamadı.';
  END IF;

  IF NOT public.can_view_live_stream(
    v_stream.host_id, v_stream.visibility, v_stream.school_scope, v_stream.school_code, v_me
  ) THEN
    RAISE EXCEPTION 'Bu canlı yayına erişim izniniz yok.' USING ERRCODE = '42501';
  END IF;

  IF v_me <> v_stream.host_id THEN
    INSERT INTO public.live_stream_viewers (stream_id, viewer_id, joined_at, last_seen_at, left_at)
    VALUES (p_stream_id, v_me, now(), now(), NULL)
    ON CONFLICT (stream_id, viewer_id)
    DO UPDATE SET
      last_seen_at = now(),
      left_at = NULL;
  END IF;

  SELECT * INTO v_stream
  FROM public.live_streams
  WHERE id = p_stream_id;

  RETURN to_jsonb(v_stream);
END;
$$;

REVOKE ALL ON FUNCTION public.join_live_stream(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.join_live_stream(uuid) TO authenticated;

-- RPC: leave a live stream
CREATE OR REPLACE FUNCTION public.leave_live_stream(p_stream_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RETURN;
  END IF;

  UPDATE public.live_stream_viewers
  SET left_at = now(),
      last_seen_at = now()
  WHERE stream_id = p_stream_id
    AND viewer_id = v_me
    AND left_at IS NULL;

  DELETE FROM public.live_stream_signals
  WHERE stream_id = p_stream_id
    AND (from_user_id = v_me OR to_user_id = v_me);
END;
$$;

REVOKE ALL ON FUNCTION public.leave_live_stream(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.leave_live_stream(uuid) TO authenticated;

-- Add tables to Supabase Realtime publication idempotently
DO $$
DECLARE
  v_tbl text;
BEGIN
  FOREACH v_tbl IN ARRAY ARRAY[
    'follow_requests',
    'live_streams',
    'live_stream_viewers',
    'live_stream_signals',
    'live_stream_messages'
  ]
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = v_tbl
    ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_tbl);
    END IF;
  END LOOP;
END $$;
