-- Migration 017: Social Media Feed Part 1 (Text Posts, Follow & Close Friends, Likes & Comments)
-- 3 post visibility levels: 'public' (Herkese Açık), 'followers' (Takipçilerim), 'close_friends' (Yakın Arkadaşlarım)

-- 1. Shared helper to check bidirectional user blocks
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
  SELECT COALESCE(
    (
      SELECT true
      FROM public.user_blocks b
      WHERE (b.blocker_id = p_user_a AND b.blocked_id = p_user_b)
         OR (b.blocker_id = p_user_b AND b.blocked_id = p_user_a)
      LIMIT 1
    ),
    false
  );
$$;

REVOKE ALL ON FUNCTION public.is_blocked_between(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_blocked_between(uuid, uuid) TO authenticated;

-- 2. Follow Graph (`user_follows`)
CREATE TABLE IF NOT EXISTS public.user_follows (
  follower_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  following_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (follower_id, following_id),
  CHECK (follower_id <> following_id)
);

CREATE INDEX IF NOT EXISTS idx_user_follows_following_created
  ON public.user_follows (following_id, created_at DESC);

ALTER TABLE public.user_follows ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "follows_select_non_blocked" ON public.user_follows;
CREATE POLICY "follows_select_non_blocked" ON public.user_follows
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) IS NOT NULL
    AND NOT public.is_blocked_between((select auth.uid()), follower_id)
    AND NOT public.is_blocked_between((select auth.uid()), following_id)
  );

DROP POLICY IF EXISTS "follows_insert_own" ON public.user_follows;
CREATE POLICY "follows_insert_own" ON public.user_follows
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = follower_id
    AND follower_id <> following_id
    AND NOT public.is_blocked_between((select auth.uid()), following_id)
  );

DROP POLICY IF EXISTS "follows_delete_own_or_target" ON public.user_follows;
CREATE POLICY "follows_delete_own_or_target" ON public.user_follows
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = follower_id
    OR (select auth.uid()) = following_id
  );

GRANT SELECT, INSERT, DELETE ON public.user_follows TO authenticated;

-- 3. Close Friends (`close_friends`) — strictly private to owner_id
CREATE TABLE IF NOT EXISTS public.close_friends (
  owner_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  friend_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (owner_id, friend_id),
  CHECK (owner_id <> friend_id)
);

CREATE INDEX IF NOT EXISTS idx_close_friends_friend_id
  ON public.close_friends (friend_id);

ALTER TABLE public.close_friends ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "close_friends_select_own" ON public.close_friends;
CREATE POLICY "close_friends_select_own" ON public.close_friends
  FOR SELECT TO authenticated
  USING ((select auth.uid()) = owner_id);

DROP POLICY IF EXISTS "close_friends_insert_own" ON public.close_friends;
CREATE POLICY "close_friends_insert_own" ON public.close_friends
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = owner_id
    AND owner_id <> friend_id
    AND NOT public.is_blocked_between((select auth.uid()), friend_id)
  );

DROP POLICY IF EXISTS "close_friends_delete_own" ON public.close_friends;
CREATE POLICY "close_friends_delete_own" ON public.close_friends
  FOR DELETE TO authenticated
  USING ((select auth.uid()) = owner_id);

GRANT SELECT, INSERT, DELETE ON public.close_friends TO authenticated;

-- 4. Social Feed Posts (`feed_posts`) — media columns prepared for Part 2+ Drive E2EE integration
CREATE TABLE IF NOT EXISTS public.feed_posts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  author_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  visibility text NOT NULL DEFAULT 'public' CHECK (
    visibility IN ('public', 'followers', 'close_friends')
  ),
  media_type text NOT NULL DEFAULT 'text' CHECK (
    media_type IN ('text', 'image', 'video')
  ),
  body text NOT NULL DEFAULT '' CHECK (char_length(body) <= 2000),
  drive_file_id text,
  media_key text,
  media_nonce text,
  media_mime text,
  encryption_version smallint NOT NULL DEFAULT 0,
  is_nsfw boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (media_type <> 'text' OR char_length(trim(body)) BETWEEN 1 AND 2000)
);

CREATE INDEX IF NOT EXISTS idx_feed_posts_created
  ON public.feed_posts (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feed_posts_author_created
  ON public.feed_posts (author_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feed_posts_visibility_created
  ON public.feed_posts (visibility, created_at DESC);

-- 5. Visibility + block enforcement function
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

REVOKE ALL ON FUNCTION public.can_view_feed_post(uuid, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid) TO authenticated;

ALTER TABLE public.feed_posts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "feed_posts_select_visible" ON public.feed_posts;
CREATE POLICY "feed_posts_select_visible" ON public.feed_posts
  FOR SELECT TO authenticated
  USING (public.can_view_feed_post(author_id, visibility, (select auth.uid())));

DROP POLICY IF EXISTS "feed_posts_insert_own" ON public.feed_posts;
CREATE POLICY "feed_posts_insert_own" ON public.feed_posts
  FOR INSERT TO authenticated
  WITH CHECK ((select auth.uid()) = author_id);

DROP POLICY IF EXISTS "feed_posts_update_own" ON public.feed_posts;
CREATE POLICY "feed_posts_update_own" ON public.feed_posts
  FOR UPDATE TO authenticated
  USING ((select auth.uid()) = author_id)
  WITH CHECK ((select auth.uid()) = author_id);

DROP POLICY IF EXISTS "feed_posts_delete_own_or_mod" ON public.feed_posts;
CREATE POLICY "feed_posts_delete_own_or_mod" ON public.feed_posts
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = author_id
    OR public.is_moderator((select auth.uid()))
  );

GRANT SELECT, INSERT, UPDATE, DELETE ON public.feed_posts TO authenticated;

-- 6. Likes (`feed_likes`)
CREATE TABLE IF NOT EXISTS public.feed_likes (
  post_id uuid NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_likes_user_id
  ON public.feed_likes (user_id);

ALTER TABLE public.feed_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "feed_likes_select_visible" ON public.feed_likes;
CREATE POLICY "feed_likes_select_visible" ON public.feed_likes
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.feed_posts p
      WHERE p.id = feed_likes.post_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()))
    )
    AND NOT public.is_blocked_between((select auth.uid()), user_id)
  );

DROP POLICY IF EXISTS "feed_likes_insert_visible" ON public.feed_likes;
CREATE POLICY "feed_likes_insert_visible" ON public.feed_likes
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = user_id
    AND EXISTS (
      SELECT 1
      FROM public.feed_posts p
      WHERE p.id = feed_likes.post_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()))
    )
  );

DROP POLICY IF EXISTS "feed_likes_delete_own" ON public.feed_likes;
CREATE POLICY "feed_likes_delete_own" ON public.feed_likes
  FOR DELETE TO authenticated
  USING ((select auth.uid()) = user_id);

GRANT SELECT, INSERT, DELETE ON public.feed_likes TO authenticated;

-- 7. Comments (`feed_comments`)
CREATE TABLE IF NOT EXISTS public.feed_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  author_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  body text NOT NULL CHECK (char_length(trim(body)) BETWEEN 1 AND 600),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_feed_comments_post_created
  ON public.feed_comments (post_id, created_at ASC);

ALTER TABLE public.feed_comments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "feed_comments_select_visible" ON public.feed_comments;
CREATE POLICY "feed_comments_select_visible" ON public.feed_comments
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.feed_posts p
      WHERE p.id = feed_comments.post_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()))
    )
    AND NOT public.is_blocked_between((select auth.uid()), author_id)
  );

DROP POLICY IF EXISTS "feed_comments_insert_visible" ON public.feed_comments;
CREATE POLICY "feed_comments_insert_visible" ON public.feed_comments
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = author_id
    AND EXISTS (
      SELECT 1
      FROM public.feed_posts p
      WHERE p.id = feed_comments.post_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()))
    )
  );

DROP POLICY IF EXISTS "feed_comments_delete_allowed" ON public.feed_comments;
CREATE POLICY "feed_comments_delete_allowed" ON public.feed_comments
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = author_id
    OR public.is_moderator((select auth.uid()))
    OR EXISTS (
      SELECT 1
      FROM public.feed_posts p
      WHERE p.id = feed_comments.post_id
        AND p.author_id = (select auth.uid())
    )
  );

GRANT SELECT, INSERT, DELETE ON public.feed_comments TO authenticated;
