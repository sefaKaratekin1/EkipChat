-- Migration 025: v1.0.35 Allow authors to delete their own posts/comments; restrict others strictly to moderators

DROP POLICY IF EXISTS "feed_posts_delete_mod_only" ON public.feed_posts;
DROP POLICY IF EXISTS "feed_posts_delete_own_or_mod" ON public.feed_posts;
CREATE POLICY "feed_posts_delete_own_or_mod" ON public.feed_posts
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = author_id
    OR public.is_moderator((select auth.uid()))
  );

DROP POLICY IF EXISTS "feed_comments_delete_mod_only" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_delete_allowed" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_delete_own_or_mod" ON public.feed_comments;
CREATE POLICY "feed_comments_delete_own_or_mod" ON public.feed_comments
  FOR DELETE TO authenticated
  USING (
    (select auth.uid()) = author_id
    OR public.is_moderator((select auth.uid()))
  );
