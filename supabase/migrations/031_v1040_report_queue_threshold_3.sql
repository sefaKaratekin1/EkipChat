-- Migration 031: Route 1+ reported posts to MOD Review Queue immediately;
-- automatically hide from the feed at 3+ unique open reports; moderator approval restores to feed.

CREATE INDEX IF NOT EXISTS idx_feed_posts_reported_queue
  ON public.feed_posts (report_count DESC, updated_at DESC)
  WHERE moderation_status = 'under_review' OR report_count > 0;

-- Allow moderators to inspect both under_review posts AND 1–2 reported posts in Review Queue
DROP POLICY IF EXISTS "feed_posts_select_visible" ON public.feed_posts;
CREATE POLICY "feed_posts_select_visible" ON public.feed_posts
  FOR SELECT TO authenticated
  USING (
    (
      public.is_moderator((select auth.uid()))
      AND (moderation_status = 'under_review' OR report_count > 0)
    )
    OR (
      moderation_status = 'under_review'
      AND (select auth.uid()) = author_id
    )
    OR (
      moderation_status <> 'under_review'
      AND public.can_view_feed_post(
        author_id,
        visibility,
        (select auth.uid()),
        school_scope,
        school_code
      )
    )
  );

-- Auto-hide threshold: >= 3 unique open reports (1–2 stay live in feed while appearing in Review Queue)
CREATE OR REPLACE FUNCTION public.report_feed_post(
  p_post_id uuid,
  p_reason text,
  p_details text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_reason text := lower(trim(COALESCE(p_reason, '')));
  v_details text := left(trim(COALESCE(p_details, '')), 500);
  v_post record;
  v_count integer := 0;
  v_moved boolean := false;
  v_next_status text;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  IF v_reason NOT IN ('spam', 'harassment', 'inappropriate', 'misinformation', 'other') THEN
    RAISE EXCEPTION 'Geçersiz şikayet sebebi.';
  END IF;

  SELECT p.id, p.author_id, p.visibility, p.school_scope, p.school_code, p.moderation_status
    INTO v_post
  FROM public.feed_posts p
  WHERE p.id = p_post_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Gönderi bulunamadı.';
  END IF;

  IF v_post.author_id = v_me THEN
    RAISE EXCEPTION 'Kendi gönderinizi şikayet edemezsiniz.';
  END IF;

  IF v_post.moderation_status <> 'under_review'
     AND NOT public.can_view_feed_post(
       v_post.author_id,
       v_post.visibility,
       v_me,
       v_post.school_scope,
       v_post.school_code
     ) THEN
    RAISE EXCEPTION 'Bu gönderiyi şikayet etme yetkiniz yok.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.feed_post_reports r
    WHERE r.post_id = p_post_id
      AND r.reporter_id = v_me
  ) THEN
    RAISE EXCEPTION 'Bu gönderiyi zaten şikayet ettiniz.';
  END IF;

  INSERT INTO public.feed_post_reports (post_id, reporter_id, reason, details, status)
  VALUES (p_post_id, v_me, v_reason, v_details, 'open');

  SELECT count(*)::int
    INTO v_count
  FROM public.feed_post_reports r
  WHERE r.post_id = p_post_id
    AND r.status = 'open';

  v_next_status := v_post.moderation_status;
  IF v_count >= 3 AND v_post.moderation_status = 'active' THEN
    v_next_status := 'under_review';
    v_moved := true;
  END IF;

  PERFORM set_config('app.bypass_mod_guard', 'on', true);

  IF v_moved THEN
    UPDATE public.feed_posts
    SET report_count = v_count,
        moderation_status = 'under_review',
        updated_at = now()
    WHERE id = p_post_id;
  ELSE
    UPDATE public.feed_posts
    SET report_count = v_count
    WHERE id = p_post_id;
  END IF;

  RETURN jsonb_build_object(
    'report_count', v_count,
    'moved_to_review', v_moved,
    'moderation_status', v_next_status
  );
END;
$$;

REVOKE ALL ON FUNCTION public.report_feed_post(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.report_feed_post(uuid, text, text) TO authenticated;

-- Count all posts in MOD Review Queue (1+ open reports OR under_review)
CREATE OR REPLACE FUNCTION public.mod_count_review_posts()
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT CASE
    WHEN auth.uid() IS NULL OR NOT public.is_moderator(auth.uid()) THEN 0
    ELSE (
      SELECT count(*)::int
      FROM public.feed_posts p
      WHERE p.moderation_status = 'under_review'
         OR p.report_count > 0
    )
  END;
$$;

REVOKE ALL ON FUNCTION public.mod_count_review_posts() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_count_review_posts() TO authenticated;
