-- Migration 030: v1.0.40 Quote Posts, Post Reporting & Auto Review Queue (>3 reports),
-- @Mentions, Blue #Hashtags, and Instagram-Style Profile Stats.

-- 1. Extend `feed_posts` with quote, tag, mention, and moderation columns
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS quoted_post_id uuid REFERENCES public.feed_posts(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS hashtags text[] NOT NULL DEFAULT '{}'::text[],
  ADD COLUMN IF NOT EXISTS mentioned_user_ids uuid[] NOT NULL DEFAULT '{}'::uuid[],
  ADD COLUMN IF NOT EXISTS moderation_status text NOT NULL DEFAULT 'active',
  ADD COLUMN IF NOT EXISTS report_count integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS reviewed_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS reviewed_at timestamptz;

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_moderation_status_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_moderation_status_check
  CHECK (moderation_status IN ('active', 'under_review', 'approved'));

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_report_count_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_report_count_check
  CHECK (report_count >= 0);

CREATE INDEX IF NOT EXISTS idx_feed_posts_quoted_post_id
  ON public.feed_posts (quoted_post_id)
  WHERE quoted_post_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_feed_posts_hashtags_gin
  ON public.feed_posts USING GIN (hashtags);

CREATE INDEX IF NOT EXISTS idx_feed_posts_mentioned_users_gin
  ON public.feed_posts USING GIN (mentioned_user_ids);

CREATE INDEX IF NOT EXISTS idx_feed_posts_author_created
  ON public.feed_posts (author_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_feed_posts_under_review
  ON public.feed_posts (updated_at DESC)
  WHERE moderation_status = 'under_review';

-- 2. Post reports table (`feed_post_reports`)
CREATE TABLE IF NOT EXISTS public.feed_post_reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  reporter_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  reason text NOT NULL CHECK (reason IN ('spam', 'harassment', 'inappropriate', 'misinformation', 'other')),
  details text NOT NULL DEFAULT '' CHECK (char_length(details) <= 500),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewed', 'dismissed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (post_id, reporter_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_reports_post_status
  ON public.feed_post_reports (post_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_feed_post_reports_reporter
  ON public.feed_post_reports (reporter_id);

ALTER TABLE public.feed_post_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "feed_post_reports_select_own_or_mod" ON public.feed_post_reports;
CREATE POLICY "feed_post_reports_select_own_or_mod" ON public.feed_post_reports
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) = reporter_id
    OR public.is_moderator((select auth.uid()))
  );

DROP POLICY IF EXISTS "feed_post_reports_insert_own" ON public.feed_post_reports;
CREATE POLICY "feed_post_reports_insert_own" ON public.feed_post_reports
  FOR INSERT TO authenticated
  WITH CHECK ((select auth.uid()) = reporter_id);

DROP POLICY IF EXISTS "feed_post_reports_update_mod" ON public.feed_post_reports;
CREATE POLICY "feed_post_reports_update_mod" ON public.feed_post_reports
  FOR UPDATE TO authenticated
  USING (public.is_moderator((select auth.uid())))
  WITH CHECK (public.is_moderator((select auth.uid())));

DROP POLICY IF EXISTS "feed_post_reports_delete_mod" ON public.feed_post_reports;
CREATE POLICY "feed_post_reports_delete_mod" ON public.feed_post_reports
  FOR DELETE TO authenticated
  USING (public.is_moderator((select auth.uid())));

GRANT SELECT, INSERT ON public.feed_post_reports TO authenticated;
GRANT SELECT ON public.feed_post_reports TO service_role;

-- 3. Turkish-safe hashtag extraction helper
CREATE OR REPLACE FUNCTION public.extract_hashtags_from_text(p_body text)
RETURNS text[]
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT COALESCE(
    (
      SELECT array_agg(tag ORDER BY first_pos)
      FROM (
        SELECT
          lower(replace(replace(m[1], 'İ', 'i'), 'I', 'i')) AS tag,
          min(ord) AS first_pos
        FROM regexp_matches(
          regexp_replace(COALESCE(p_body, ''), 'https?://\S+', ' ', 'gi'),
          '(?:^|[\s(,.:;!?/\[\]{"''])#([a-zA-Z0-9_çğıöşüÇĞİÖŞÜâîûÂÎÛ]{1,40})',
          'g'
        ) WITH ORDINALITY AS t(m, ord)
        GROUP BY lower(replace(replace(m[1], 'İ', 'i'), 'I', 'i'))
        ORDER BY min(ord)
        LIMIT 20
      ) sub
    ),
    '{}'::text[]
  );
$$;

-- 4. Extract hashtags & @mentions and validate quoted posts
CREATE OR REPLACE FUNCTION public.extract_feed_post_tags_and_validate_quote()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_clean_body text;
  v_usernames text[];
  v_quoted record;
BEGIN
  v_clean_body := regexp_replace(COALESCE(NEW.body, ''), 'https?://\S+', ' ', 'gi');
  NEW.hashtags := public.extract_hashtags_from_text(NEW.body);

  SELECT COALESCE(array_agg(DISTINCT lower(m[1])), '{}'::text[])
    INTO v_usernames
  FROM regexp_matches(
    v_clean_body,
    '(?:^|[\s(,.:;!?/\[\]{"''])@([a-zA-Z0-9_.]{3,24})',
    'g'
  ) AS t(m);

  IF array_length(v_usernames, 1) IS NOT NULL THEN
    SELECT COALESCE(array_agg(sub.id), '{}'::uuid[])
      INTO NEW.mentioned_user_ids
    FROM (
      SELECT p.id
      FROM public.profiles p
      WHERE lower(p.username) = ANY(v_usernames)
        AND p.id <> NEW.author_id
        AND NOT public.is_blocked_between(NEW.author_id, p.id)
      LIMIT 20
    ) sub;
  ELSE
    NEW.mentioned_user_ids := '{}'::uuid[];
  END IF;

  IF NEW.quoted_post_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.quoted_post_id IS DISTINCT FROM OLD.quoted_post_id) THEN
    IF NEW.id IS NOT NULL AND NEW.quoted_post_id = NEW.id THEN
      RAISE EXCEPTION 'Bir gönderi kendisine yanıt veremez.';
    END IF;

    SELECT q.id, q.author_id, q.visibility, q.school_scope, q.school_code, q.moderation_status
      INTO v_quoted
    FROM public.feed_posts q
    WHERE q.id = NEW.quoted_post_id;

    IF NOT FOUND
       OR v_quoted.moderation_status = 'under_review'
       OR NOT public.can_view_feed_post(
         v_quoted.author_id,
         v_quoted.visibility,
         NEW.author_id,
         v_quoted.school_scope,
         v_quoted.school_code
       ) THEN
      RAISE EXCEPTION 'Yanıtlanan gönderi bulunamadı veya erişim izniniz yok.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_posts_tags_and_quote ON public.feed_posts;
CREATE TRIGGER trg_feed_posts_tags_and_quote
  BEFORE INSERT OR UPDATE OF body, quoted_post_id ON public.feed_posts
  FOR EACH ROW
  EXECUTE FUNCTION public.extract_feed_post_tags_and_validate_quote();

-- 5. Protect moderation columns from non-moderator direct updates
CREATE OR REPLACE FUNCTION public.protect_feed_post_moderation_columns()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF current_setting('app.bypass_mod_guard', true) = 'on'
     OR auth.uid() IS NULL
     OR public.is_moderator(auth.uid()) THEN
    RETURN NEW;
  END IF;

  IF NEW.moderation_status IS DISTINCT FROM OLD.moderation_status
     OR NEW.report_count IS DISTINCT FROM OLD.report_count
     OR NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
     OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at THEN
    RAISE EXCEPTION 'Moderasyon alanları yalnızca moderatörler tarafından değiştirilebilir.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_posts_protect_moderation ON public.feed_posts;
CREATE TRIGGER trg_feed_posts_protect_moderation
  BEFORE UPDATE ON public.feed_posts
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_feed_post_moderation_columns();

-- 6. Update SELECT policy on `feed_posts` to quarantine `under_review` posts
-- (Keep 5-arg `can_view_feed_post` signature unchanged for `feed-media` compatibility.)
DROP POLICY IF EXISTS "feed_posts_select_visible" ON public.feed_posts;
CREATE POLICY "feed_posts_select_visible" ON public.feed_posts
  FOR SELECT TO authenticated
  USING (
    (
      moderation_status = 'under_review'
      AND (
        public.is_moderator((select auth.uid()))
        OR (select auth.uid()) = author_id
      )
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

-- 7. RPC: report a post (auto-quarantine into Review Queue when unique open reports > 3)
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
  IF v_count > 3 AND v_post.moderation_status = 'active' THEN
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

-- 8. RPC: moderator approves/restores or deletes a post in Review Queue
CREATE OR REPLACE FUNCTION public.mod_review_feed_post(
  p_post_id uuid,
  p_action text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_action text := lower(trim(COALESCE(p_action, '')));
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Yalnızca moderatörler inceleme işlemi yapabilir.' USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('app.bypass_mod_guard', 'on', true);

  IF v_action = 'approve' THEN
    UPDATE public.feed_posts
    SET moderation_status = 'approved',
        report_count = 0,
        reviewed_by = v_me,
        reviewed_at = now(),
        updated_at = now()
    WHERE id = p_post_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Gönderi bulunamadı.';
    END IF;

    UPDATE public.feed_post_reports
    SET status = 'dismissed'
    WHERE post_id = p_post_id
      AND status = 'open';

    RETURN jsonb_build_object('action', 'approved');
  ELSIF v_action = 'delete' THEN
    DELETE FROM public.feed_posts
    WHERE id = p_post_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Gönderi bulunamadı.';
    END IF;

    RETURN jsonb_build_object('action', 'deleted');
  ELSE
    RAISE EXCEPTION 'Geçersiz moderasyon işlemi.';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.mod_review_feed_post(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_review_feed_post(uuid, text) TO authenticated;

-- 9. RPC: count posts waiting in moderator Review Queue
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
    )
  END;
$$;

REVOKE ALL ON FUNCTION public.mod_count_review_posts() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_count_review_posts() TO authenticated;

-- 10. RPC: profile social stats (visible posts, followers, following)
CREATE OR REPLACE FUNCTION public.get_profile_social_stats(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_posts integer := 0;
  v_followers integer := 0;
  v_following integer := 0;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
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
    'following_count', v_following
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_profile_social_stats(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_profile_social_stats(uuid) TO authenticated;

-- 11. Backfill hashtags on existing posts
UPDATE public.feed_posts
SET hashtags = public.extract_hashtags_from_text(body)
WHERE body LIKE '%#%';
