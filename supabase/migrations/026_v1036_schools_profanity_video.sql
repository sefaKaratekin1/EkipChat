-- Migration 026: v1.0.36 Schools (DBFL/TOBB + Osmaniye/Adana/Hatay),
-- Server-side Profanity & Self-Harm Blocking, and Encrypted Video Post Metadata.

-- 1. User school column (`profiles.school_code`)
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS school_code text;

CREATE INDEX IF NOT EXISTS idx_profiles_school_code
  ON public.profiles (school_code);

-- Prevent non-moderators from changing their school after initial selection.
-- Allows:
--   a) First-time assignment when OLD.school_code IS NULL
--   b) SQL Editor / service_role manual updates (auth.uid() IS NULL)
--   c) Moderators fixing wrong/troll selections
CREATE OR REPLACE FUNCTION public.protect_profile_school_code()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE'
     AND NEW.school_code IS DISTINCT FROM OLD.school_code
     AND OLD.school_code IS NOT NULL
     AND auth.uid() IS NOT NULL
     AND NOT public.is_moderator(auth.uid()) THEN
    RAISE EXCEPTION 'Okul seçimi yalnızca moderatörler tarafından değiştirilebilir.';
  END IF;

  IF NEW.school_code IS NOT NULL THEN
    NEW.school_code := lower(trim(NEW.school_code));
    IF NEW.school_code !~ '^[a-z0-9_]{3,64}$' THEN
      RAISE EXCEPTION 'Geçersiz okul kodu.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_protect_school ON public.profiles;
CREATE TRIGGER trg_profiles_protect_school
  BEFORE INSERT OR UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_profile_school_code();

-- Moderator RPC to fix any user's school selection
CREATE OR REPLACE FUNCTION public.mod_set_user_school(
  p_user_id uuid,
  p_school_code text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_clean text := lower(trim(COALESCE(p_school_code, '')));
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Yalnızca moderatörler okul bilgisini güncelleyebilir.';
  END IF;
  IF v_clean !~ '^[a-z0-9_]{3,64}$' THEN
    RAISE EXCEPTION 'Geçersiz okul kodu.';
  END IF;

  UPDATE public.profiles
  SET school_code = v_clean
  WHERE id = p_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kullanıcı bulunamadı.';
  END IF;

  RETURN v_clean;
END;
$$;

REVOKE ALL ON FUNCTION public.mod_set_user_school(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_set_user_school(uuid, text) TO authenticated;

-- 2. School scope + encrypted video thumbnail/duration metadata on `feed_posts`
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS school_scope text NOT NULL DEFAULT 'all',
  ADD COLUMN IF NOT EXISTS school_code text,
  ADD COLUMN IF NOT EXISTS thumb_drive_file_id text,
  ADD COLUMN IF NOT EXISTS thumb_media_key text,
  ADD COLUMN IF NOT EXISTS thumb_media_nonce text,
  ADD COLUMN IF NOT EXISTS media_duration_ms integer;

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_school_scope_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_school_scope_check
  CHECK (school_scope IN ('all', 'school'));

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_media_duration_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_media_duration_check
  CHECK (media_duration_ms IS NULL OR (media_duration_ms BETWEEN 1 AND 31000));

CREATE INDEX IF NOT EXISTS idx_feed_posts_school_created
  ON public.feed_posts (school_scope, school_code, created_at DESC);

-- Author cannot spoof another school when posting with school_scope = 'school'
CREATE OR REPLACE FUNCTION public.enforce_feed_post_school_scope()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_author_school text;
BEGIN
  IF NEW.school_scope = 'school' THEN
    SELECT p.school_code
      INTO v_author_school
      FROM public.profiles p
      WHERE p.id = NEW.author_id;

    IF v_author_school IS NULL OR trim(v_author_school) = '' THEN
      RAISE EXCEPTION 'Okulum kapsamında paylaşım yapmak için önce okulunuzu seçmelisiniz.';
    END IF;
    NEW.school_code := lower(trim(v_author_school));
  ELSE
    NEW.school_scope := 'all';
    NEW.school_code := NULL;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_posts_enforce_school ON public.feed_posts;
CREATE TRIGGER trg_feed_posts_enforce_school
  BEFORE INSERT OR UPDATE ON public.feed_posts
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_feed_post_school_scope();

-- 3. Server-side profanity & self-harm / death-wish blocker (posts & comments)
-- Accurate 1:1 translation mapping (length 17 -> 17)
CREATE OR REPLACE FUNCTION public.fold_turkish_text(p_text text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT translate(
    lower(replace(replace(COALESCE(p_text, ''), 'İ', 'i'), 'I', 'i')),
    'çğıöşüâîû@401!3$5',
    'cgiosuaiuaaoiiess'
  );
$$;

CREATE OR REPLACE FUNCTION public.check_blocked_feed_text(p_text text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_folded text := public.fold_turkish_text(p_text);
BEGIN
  IF btrim(v_folded) = '' THEN
    RETURN NULL;
  END IF;

  -- Self-harm, suicide encouragement, death wishes, severe bullying
  IF v_folded ~ '(^|[^a-z0-9])(oldur[\s._*\-]+kendin[a-z]*|kendin[a-z]*[\s._*\-]+oldur[a-z]*|kendin[a-z]*[\s._*\-]+(as|kes|yak|vur|bog)[a-z]*|kendin[a-z]*[\s._*\-]+(balkondan|camdan|catidan|kopruden)[\s._*\-]+at[a-z]*|(balkondan|camdan|catidan|kopruden)[\s._*\-]+atla[a-z]*|canin[a-z]*[\s._*\-]+kiy[a-z]*|intihar[\s._*\-]+(et|etsene|edsen|edin|edeyim|yap)[a-z]*|acindan[\s._*\-]+geber[a-z]*|geber(sen|sin|ip|e|in|irsin|ir|se|s[ei]n|mek|mekten|git|[\s._*\-]+artik)?|ol[\s._*\-]+(de|ve)[\s._*\-]+kurtul[a-z]*|olsen[\s._*\-]+keske|keske[\s._*\-]+olsen|keske[\s._*\-]+gebersen|olmen[\s._*\-]+(lazim|gerek|sart)[a-z]*|yasamay[a-z]*[\s._*\-]+hak[\s._*\-]+etmi[a-z]*|yasama[\s._*\-]+artik|dunyadan[\s._*\-]+(silin|defol|yok[\s._*\-]+ol)[a-z]*|allah[\s._*\-]+belan[a-z]*[\s._*\-]+versin|kan[\s._*\-]+kus[a-z]*|kanser[\s._*\-]+ol[a-z]*|soyunu[\s._*\-]+sopunu|baban[a-z]*[\s._*\-]+olsun|anan[a-z]*[\s._*\-]+olsun|kill[\s._*\-]+yourself|go[\s._*\-]+die|hope[\s._*\-]+you[\s._*\-]+die|commit[\s._*\-]+suicide)([^a-z0-9]|$)' THEN
    RETURN 'Kendine zarar verme, ölüm dileği veya ağır zorbalık içeren ifadeler paylaşılamaz.';
  END IF;

  -- Spaced short slurs
  IF v_folded ~ '(^|[^a-z0-9])(a[\s._*\-]+q|a[\s._*\-]+m[\s._*\-]+[kq]|m[\s._*\-]+[kq]|o[\s._*\-]+c|s[\s._*\-]+g)([^a-z0-9]|$)' THEN
    RETURN 'Küfür veya uygunsuz ifadeler içeren metin paylaşılamaz.';
  END IF;

  -- Word-boundary Turkish & English slurs
  IF v_folded ~ '(^|[^a-z0-9])(aq+|amk+[a-z]*|amq+[a-z]*|mk|mq|sg|oc(u|um|un|lar|ler)?|amina(koy[a-z]*)?|amini[a-z]*|aminakoy[a-z]*|amc[il]k[a-z]*|amcig[a-z]*|orospu[a-z]*|oruspu[a-z]*|orosbu[a-z]*|pic(lik|ler|i|in|e|tir|im)?|siktir[a-z]*|siker[a-z]*|sikey[a-z]*|sikis[a-z]*|sikic[a-z]*|sikim[a-z]*|sikik[a-z]*|siktig[a-z]*|sik(in|er|me|ti|se|yim|cem|eym)?|yarr?ak[a-z]*|yarr?ag[a-z]*|dalyarr?ak[a-z]*|got(u|un|unu|une|um|ume|veren|os|ler|e|ten|tu)?|pezeven[kg][a-z]*|kahpe[a-z]*|kaltak[a-z]*|fahise[a-z]*|yavsak[a-z]*|yavsag[a-z]*|ibne[a-z]*|pust[a-z]*|serefsiz[a-z]*|haysiyetsiz[a-z]*|namussuz[a-z]*|gavat[a-z]*|kavat[a-z]*|sic(ayim|arim|tim|mis|t[ai])[a-z]*|bok(tan|u|un|unu|lu|lar|a|uyla)?|fuck[a-z]*|motherfuck[a-z]*|shit[a-z]*|bitch[a-z]*|asshole[a-z]*|dickhead[a-z]*|cunt[a-z]*|bastard[a-z]*|whore[a-z]*|slut[a-z]*|kys)([^a-z0-9]|$)' THEN
    RETURN 'Küfür veya uygunsuz ifadeler içeren metin paylaşılamaz.';
  END IF;

  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_clean_feed_text()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_reason text;
BEGIN
  v_reason := public.check_blocked_feed_text(NEW.body);
  IF v_reason IS NOT NULL THEN
    RAISE EXCEPTION '%', v_reason USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_posts_clean_text ON public.feed_posts;
CREATE TRIGGER trg_feed_posts_clean_text
  BEFORE INSERT OR UPDATE OF body ON public.feed_posts
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_clean_feed_text();

DROP TRIGGER IF EXISTS trg_feed_comments_clean_text ON public.feed_comments;
CREATE TRIGGER trg_feed_comments_clean_text
  BEFORE INSERT OR UPDATE OF body ON public.feed_comments
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_clean_feed_text();

-- 4. Update `can_view_feed_post` with school scope + moderator override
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
SET search_path = public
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

-- Keep 3-arg signature for backward compatibility (defaults to 'all', NULL)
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
  SELECT public.can_view_feed_post(p_author_id, p_visibility, p_viewer_id, 'all', NULL);
$$;

REVOKE ALL ON FUNCTION public.can_view_feed_post(uuid, text, uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid, text, text) TO authenticated;
REVOKE ALL ON FUNCTION public.can_view_feed_post(uuid, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid) TO authenticated;

-- Update RLS policies to enforce school_scope & school_code everywhere
DROP POLICY IF EXISTS "feed_posts_select_visible" ON public.feed_posts;
CREATE POLICY "feed_posts_select_visible" ON public.feed_posts
  FOR SELECT TO authenticated
  USING (
    public.can_view_feed_post(
      author_id,
      visibility,
      (select auth.uid()),
      school_scope,
      school_code
    )
  );

DROP POLICY IF EXISTS "feed_likes_select_visible" ON public.feed_likes;
CREATE POLICY "feed_likes_select_visible" ON public.feed_likes
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.feed_posts p
      WHERE p.id = feed_likes.post_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()), p.school_scope, p.school_code)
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
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()), p.school_scope, p.school_code)
    )
  );

DROP POLICY IF EXISTS "feed_comments_select_visible" ON public.feed_comments;
CREATE POLICY "feed_comments_select_visible" ON public.feed_comments
  FOR SELECT TO authenticated
  USING (
    (select auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.feed_posts p
      WHERE p.id = feed_comments.post_id
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()), p.school_scope, p.school_code)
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
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()), p.school_scope, p.school_code)
    )
  );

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
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()), p.school_scope, p.school_code)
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
        AND public.can_view_feed_post(p.author_id, p.visibility, (select auth.uid()), p.school_scope, p.school_code)
        AND NOT public.is_blocked_between((select auth.uid()), c.author_id)
    )
  );
