-- Migration 020: v1.0.29 Social Feed Part 2 (Multi-Photo Carousel, Music Clips, Comment Replies & Comment Likes)

-- 1. Multi-photo carousel + Music fields on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS media_items jsonb NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS music_track_id text,
  ADD COLUMN IF NOT EXISTS music_title text,
  ADD COLUMN IF NOT EXISTS music_artist text,
  ADD COLUMN IF NOT EXISTS music_artwork_url text,
  ADD COLUMN IF NOT EXISTS music_preview_url text,
  ADD COLUMN IF NOT EXISTS music_start_ms integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS music_duration_ms integer NOT NULL DEFAULT 15000;

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_media_items_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_media_items_check CHECK (
    jsonb_typeof(media_items) = 'array'
    AND jsonb_array_length(media_items) <= 5
  );

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_music_start_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_music_start_check CHECK (
    music_start_ms >= 0
    AND music_start_ms <= 29000
  );

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_music_duration_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_music_duration_check CHECK (
    music_duration_ms BETWEEN 3000 AND 30000
  );

-- 2. Threaded Comment Replies (1-level Instagram nesting on feed_comments)
ALTER TABLE public.feed_comments
  ADD COLUMN IF NOT EXISTS parent_comment_id uuid REFERENCES public.feed_comments(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS idx_feed_comments_post_parent_created
  ON public.feed_comments (post_id, parent_comment_id, created_at ASC);

CREATE OR REPLACE FUNCTION public.enforce_feed_comment_parent()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_parent_post_id uuid;
  v_parent_parent_id uuid;
BEGIN
  IF NEW.parent_comment_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT c.post_id, c.parent_comment_id
    INTO v_parent_post_id, v_parent_parent_id
    FROM public.feed_comments c
    WHERE c.id = NEW.parent_comment_id;

  IF v_parent_post_id IS NULL OR v_parent_post_id <> NEW.post_id THEN
    RAISE EXCEPTION 'parent_comment_id must belong to the same post';
  END IF;

  -- Keep 1-level Instagram nesting: replying to a reply attaches under its root parent
  IF v_parent_parent_id IS NOT NULL THEN
    NEW.parent_comment_id := v_parent_parent_id;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_comments_enforce_parent ON public.feed_comments;
CREATE TRIGGER trg_feed_comments_enforce_parent
  BEFORE INSERT ON public.feed_comments
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_feed_comment_parent();

-- 3. Comment Likes (`feed_comment_likes`)
CREATE TABLE IF NOT EXISTS public.feed_comment_likes (
  comment_id uuid NOT NULL REFERENCES public.feed_comments(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (comment_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_comment_likes_user_id
  ON public.feed_comment_likes (user_id);

ALTER TABLE public.feed_comment_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "feed_comment_likes_select_visible" ON public.feed_comment_likes;
CREATE POLICY "feed_comment_likes_select_visible" ON public.feed_comment_likes
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.feed_comments c
      JOIN public.feed_posts p ON p.id = c.post_id
      WHERE c.id = feed_comment_likes.comment_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()))
        AND NOT public.is_blocked_between((select auth.uid()), c.author_id)
    )
    AND NOT public.is_blocked_between((select auth.uid()), user_id)
  );

DROP POLICY IF EXISTS "feed_comment_likes_insert_visible" ON public.feed_comment_likes;
CREATE POLICY "feed_comment_likes_insert_visible" ON public.feed_comment_likes
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = user_id
    AND EXISTS (
      SELECT 1
      FROM public.feed_comments c
      JOIN public.feed_posts p ON p.id = c.post_id
      WHERE c.id = feed_comment_likes.comment_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()))
        AND NOT public.is_blocked_between((select auth.uid()), c.author_id)
    )
  );

DROP POLICY IF EXISTS "feed_comment_likes_delete_own" ON public.feed_comment_likes;
CREATE POLICY "feed_comment_likes_delete_own" ON public.feed_comment_likes
  FOR DELETE TO authenticated
  USING ((select auth.uid()) = user_id);

GRANT SELECT, INSERT, DELETE ON public.feed_comment_likes TO authenticated;
