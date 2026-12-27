-- Migration 037: v1.0.48 - Polls for Feed and Group Chats
-- Adds public.polls, public.poll_options, public.poll_votes with strict RLS,
-- explicit table grants, Realtime on poll_votes, and SECURITY DEFINER RPCs.

-- 1. Expand check constraints on existing tables
ALTER TABLE public.messages
  DROP CONSTRAINT IF EXISTS messages_message_type_check;
ALTER TABLE public.messages
  ADD CONSTRAINT messages_message_type_check
  CHECK (message_type = ANY (ARRAY['text', 'image', 'file', 'audio', 'system', 'call', 'poll']));

ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS poll_id uuid;

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_media_type_check;
ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_media_type_check
  CHECK (media_type = ANY (ARRAY['text', 'image', 'video', 'poll']));

-- 2. Create poll tables
CREATE TABLE IF NOT EXISTS public.polls (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  creator_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  context_type text NOT NULL CHECK (context_type IN ('feed', 'group')),
  feed_post_id uuid UNIQUE REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  conversation_id uuid REFERENCES public.conversations(id) ON DELETE CASCADE,
  question text NOT NULL CHECK (char_length(trim(question)) BETWEEN 1 AND 200),
  show_voters boolean NOT NULL DEFAULT false,
  allow_multiple boolean NOT NULL DEFAULT false,
  closes_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'feed_posts_poll_id_fkey'
      AND conrelid = 'public.feed_posts'::regclass
  ) THEN
    ALTER TABLE public.feed_posts
      ADD CONSTRAINT feed_posts_poll_id_fkey
      FOREIGN KEY (poll_id) REFERENCES public.polls(id) ON DELETE SET NULL;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.poll_options (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  poll_id uuid NOT NULL REFERENCES public.polls(id) ON DELETE CASCADE,
  option_index smallint NOT NULL CHECK (option_index >= 0 AND option_index < 6),
  label text NOT NULL CHECK (char_length(trim(label)) BETWEEN 1 AND 80),
  UNIQUE (poll_id, option_index)
);

CREATE TABLE IF NOT EXISTS public.poll_votes (
  poll_id uuid NOT NULL REFERENCES public.polls(id) ON DELETE CASCADE,
  option_id uuid NOT NULL REFERENCES public.poll_options(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (poll_id, option_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_polls_conversation_id
  ON public.polls(conversation_id)
  WHERE conversation_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_feed_posts_poll_id
  ON public.feed_posts(poll_id)
  WHERE poll_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_poll_options_poll_idx
  ON public.poll_options(poll_id, option_index);

CREATE INDEX IF NOT EXISTS idx_poll_votes_poll_user
  ON public.poll_votes(poll_id, user_id);

CREATE INDEX IF NOT EXISTS idx_poll_votes_option_id
  ON public.poll_votes(option_id);

-- 3. Explicit grants (project uses hardened default privileges)
GRANT SELECT ON public.polls, public.poll_options, public.poll_votes TO authenticated;
GRANT ALL ON public.polls, public.poll_options, public.poll_votes TO service_role;

-- 4. Enable RLS
ALTER TABLE public.polls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.poll_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.poll_votes ENABLE ROW LEVEL SECURITY;

-- 5. Visibility helper
CREATE OR REPLACE FUNCTION public.can_view_poll(p_poll_id uuid, p_viewer_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_poll public.polls%ROWTYPE;
  v_post public.feed_posts%ROWTYPE;
  v_is_banned boolean := false;
  v_is_mod boolean := false;
BEGIN
  IF p_viewer_id IS NULL OR p_poll_id IS NULL THEN
    RETURN false;
  END IF;

  SELECT * INTO v_poll FROM public.polls WHERE id = p_poll_id;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF v_poll.context_type = 'group' THEN
    IF v_poll.conversation_id IS NULL THEN
      RETURN false;
    END IF;
    IF NOT public.is_conversation_member(v_poll.conversation_id, p_viewer_id) THEN
      RETURN false;
    END IF;
    SELECT EXISTS (
      SELECT 1
      FROM public.group_moderation_states gms
      WHERE gms.conversation_id = v_poll.conversation_id
        AND gms.user_id = p_viewer_id
        AND gms.banned_until IS NOT NULL
        AND gms.banned_until > now()
    ) INTO v_is_banned;
    RETURN NOT v_is_banned;
  END IF;

  IF v_poll.context_type = 'feed' THEN
    IF v_poll.feed_post_id IS NULL THEN
      RETURN v_poll.creator_id = p_viewer_id;
    END IF;
    SELECT * INTO v_post FROM public.feed_posts WHERE id = v_poll.feed_post_id;
    IF NOT FOUND THEN
      RETURN false;
    END IF;
    IF v_post.moderation_status = 'under_review' THEN
      IF v_post.author_id = p_viewer_id THEN
        RETURN true;
      END IF;
      SELECT COALESCE(pr.is_moderator, false) INTO v_is_mod
      FROM public.profiles pr
      WHERE pr.id = p_viewer_id;
      RETURN v_is_mod;
    END IF;
    RETURN public.can_view_feed_post(
      v_post.author_id,
      v_post.visibility,
      p_viewer_id,
      v_post.school_scope,
      v_post.school_code
    );
  END IF;

  RETURN false;
END;
$$;

-- 6. RLS policies (read-only direct access; all mutations go through RPCs)
DROP POLICY IF EXISTS polls_select ON public.polls;
CREATE POLICY polls_select
  ON public.polls FOR SELECT TO authenticated
  USING (public.can_view_poll(id, auth.uid()));

DROP POLICY IF EXISTS poll_options_select ON public.poll_options;
CREATE POLICY poll_options_select
  ON public.poll_options FOR SELECT TO authenticated
  USING (public.can_view_poll(poll_id, auth.uid()));

DROP POLICY IF EXISTS poll_votes_select ON public.poll_votes;
CREATE POLICY poll_votes_select
  ON public.poll_votes FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR (
      EXISTS (
        SELECT 1
        FROM public.polls p
        WHERE p.id = poll_votes.poll_id
          AND p.show_voters = true
      )
      AND public.can_view_poll(poll_id, auth.uid())
    )
  );

-- 7. Internal summary builder (not granted directly to authenticated/anon)
CREATE OR REPLACE FUNCTION public.build_poll_summary(p_poll_id uuid, p_viewer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_poll public.polls%ROWTYPE;
  v_total_voters integer := 0;
  v_total_votes integer := 0;
  v_my_option_ids jsonb := '[]'::jsonb;
  v_options jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_poll FROM public.polls WHERE id = p_poll_id;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT
    COUNT(DISTINCT pv.user_id)::integer,
    COUNT(*)::integer
  INTO v_total_voters, v_total_votes
  FROM public.poll_votes pv
  WHERE pv.poll_id = p_poll_id;

  SELECT COALESCE(jsonb_agg(pv.option_id), '[]'::jsonb)
  INTO v_my_option_ids
  FROM public.poll_votes pv
  WHERE pv.poll_id = p_poll_id
    AND pv.user_id = p_viewer_id;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', po.id,
        'option_index', po.option_index,
        'label', po.label,
        'vote_count', COALESCE(vc.cnt, 0)
      )
      ORDER BY po.option_index
    ),
    '[]'::jsonb
  )
  INTO v_options
  FROM public.poll_options po
  LEFT JOIN (
    SELECT option_id, COUNT(*)::integer AS cnt
    FROM public.poll_votes
    WHERE poll_id = p_poll_id
    GROUP BY option_id
  ) vc ON vc.option_id = po.id
  WHERE po.poll_id = p_poll_id;

  RETURN jsonb_build_object(
    'id', v_poll.id,
    'creator_id', v_poll.creator_id,
    'context_type', v_poll.context_type,
    'feed_post_id', v_poll.feed_post_id,
    'conversation_id', v_poll.conversation_id,
    'question', v_poll.question,
    'show_voters', v_poll.show_voters,
    'allow_multiple', v_poll.allow_multiple,
    'closes_at', v_poll.closes_at,
    'created_at', v_poll.created_at,
    'is_closed', (v_poll.closes_at IS NOT NULL AND now() >= v_poll.closes_at),
    'total_voters', v_total_voters,
    'total_votes', v_total_votes,
    'my_option_ids', v_my_option_ids,
    'options', v_options
  );
END;
$$;

REVOKE ALL ON FUNCTION public.build_poll_summary(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- 8. Public RPCs
CREATE OR REPLACE FUNCTION public.create_poll(
  p_context_type text,
  p_question text,
  p_options text[],
  p_show_voters boolean DEFAULT false,
  p_allow_multiple boolean DEFAULT false,
  p_closes_at timestamptz DEFAULT NULL,
  p_feed_post_id uuid DEFAULT NULL,
  p_conversation_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_question text := trim(COALESCE(p_question, ''));
  v_clean_options text[] := ARRAY[]::text[];
  v_opt text;
  v_idx smallint := 0;
  v_poll_id uuid;
  v_is_group boolean := false;
  v_restricted boolean := false;
  v_post_author uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Oturum açık değil.';
  END IF;

  IF p_context_type NOT IN ('feed', 'group') THEN
    RAISE EXCEPTION 'Geçersiz anket türü.';
  END IF;

  IF char_length(v_question) < 1 OR char_length(v_question) > 200 THEN
    RAISE EXCEPTION 'Anket sorusu 1-200 karakter arasında olmalıdır.';
  END IF;

  IF p_options IS NULL THEN
    RAISE EXCEPTION 'En az 2 seçenek eklemelisiniz.';
  END IF;

  FOREACH v_opt IN ARRAY p_options LOOP
    v_opt := trim(COALESCE(v_opt, ''));
    IF char_length(v_opt) > 0 THEN
      IF char_length(v_opt) > 80 THEN
        RAISE EXCEPTION 'Her seçenek en fazla 80 karakter olabilir.';
      END IF;
      v_clean_options := array_append(v_clean_options, v_opt);
    END IF;
  END LOOP;

  IF array_length(v_clean_options, 1) IS NULL OR array_length(v_clean_options, 1) < 2 THEN
    RAISE EXCEPTION 'En az 2 seçenek eklemelisiniz.';
  END IF;

  IF array_length(v_clean_options, 1) > 6 THEN
    RAISE EXCEPTION 'En fazla 6 seçenek ekleyebilirsiniz.';
  END IF;

  IF p_closes_at IS NOT NULL AND p_closes_at <= now() + interval '1 minute' THEN
    RAISE EXCEPTION 'Anket bitiş tarihi gelecekte olmalıdır.';
  END IF;

  IF p_context_type = 'group' THEN
    IF p_conversation_id IS NULL THEN
      RAISE EXCEPTION 'Grup konuşması belirtilmedi.';
    END IF;
    SELECT c.is_group INTO v_is_group
    FROM public.conversations c
    WHERE c.id = p_conversation_id;
    IF NOT COALESCE(v_is_group, false) THEN
      RAISE EXCEPTION 'Anketler yalnızca grup sohbetlerinde oluşturulabilir.';
    END IF;
    IF NOT public.is_conversation_member(p_conversation_id, v_uid) THEN
      RAISE EXCEPTION 'Bu grubun üyesi değilsiniz.';
    END IF;
    SELECT EXISTS (
      SELECT 1
      FROM public.group_moderation_states gms
      WHERE gms.conversation_id = p_conversation_id
        AND gms.user_id = v_uid
        AND (
          (gms.banned_until IS NOT NULL AND gms.banned_until > now())
          OR (gms.muted_until IS NOT NULL AND gms.muted_until > now())
        )
    ) INTO v_restricted;
    IF v_restricted THEN
      RAISE EXCEPTION 'Kısıtlı durumdayken anket oluşturamazsınız.';
    END IF;
  ELSE
    IF p_feed_post_id IS NULL THEN
      RAISE EXCEPTION 'Akış gönderisi belirtilmedi.';
    END IF;
    SELECT fp.author_id INTO v_post_author
    FROM public.feed_posts fp
    WHERE fp.id = p_feed_post_id;
    IF v_post_author IS NULL OR v_post_author <> v_uid THEN
      RAISE EXCEPTION 'Bu gönderiye anket ekleme yetkiniz yok.';
    END IF;
  END IF;

  INSERT INTO public.polls (
    creator_id,
    context_type,
    feed_post_id,
    conversation_id,
    question,
    show_voters,
    allow_multiple,
    closes_at
  )
  VALUES (
    v_uid,
    p_context_type,
    CASE WHEN p_context_type = 'feed' THEN p_feed_post_id ELSE NULL END,
    CASE WHEN p_context_type = 'group' THEN p_conversation_id ELSE NULL END,
    v_question,
    COALESCE(p_show_voters, false),
    COALESCE(p_allow_multiple, false),
    p_closes_at
  )
  RETURNING id INTO v_poll_id;

  v_idx := 0;
  FOREACH v_opt IN ARRAY v_clean_options LOOP
    INSERT INTO public.poll_options (poll_id, option_index, label)
    VALUES (v_poll_id, v_idx, v_opt);
    v_idx := v_idx + 1;
  END LOOP;

  IF p_context_type = 'feed' THEN
    UPDATE public.feed_posts
    SET poll_id = v_poll_id
    WHERE id = p_feed_post_id;
  END IF;

  RETURN public.build_poll_summary(v_poll_id, v_uid);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_polls_summary(p_poll_ids uuid[])
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_pid uuid;
  v_summary jsonb;
  v_result jsonb := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL OR p_poll_ids IS NULL OR array_length(p_poll_ids, 1) IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  FOR v_pid IN SELECT DISTINCT unnest(p_poll_ids) LOOP
    IF public.can_view_poll(v_pid, v_uid) THEN
      v_summary := public.build_poll_summary(v_pid, v_uid);
      IF v_summary IS NOT NULL THEN
        v_result := v_result || jsonb_build_array(v_summary);
      END IF;
    END IF;
  END LOOP;

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.vote_poll(
  p_poll_id uuid,
  p_option_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_poll public.polls%ROWTYPE;
  v_option_exists boolean := false;
  v_already_voted boolean := false;
  v_restricted boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Oturum açık değil.';
  END IF;

  IF NOT public.can_view_poll(p_poll_id, v_uid) THEN
    RAISE EXCEPTION 'Bu ankete erişim yetkiniz yok.';
  END IF;

  SELECT * INTO v_poll FROM public.polls WHERE id = p_poll_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Anket bulunamadı.';
  END IF;

  IF v_poll.context_type = 'group' AND v_poll.conversation_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.group_moderation_states gms
      WHERE gms.conversation_id = v_poll.conversation_id
        AND gms.user_id = v_uid
        AND (
          (gms.banned_until IS NOT NULL AND gms.banned_until > now())
          OR (gms.muted_until IS NOT NULL AND gms.muted_until > now())
        )
    ) INTO v_restricted;
    IF v_restricted THEN
      RAISE EXCEPTION 'Kısıtlı durumdayken oy kullanamazsınız.';
    END IF;
  END IF;

  IF v_poll.closes_at IS NOT NULL AND now() >= v_poll.closes_at THEN
    RAISE EXCEPTION 'Anket süresi doldu.';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.poll_options po
    WHERE po.id = p_option_id
      AND po.poll_id = p_poll_id
  ) INTO v_option_exists;

  IF NOT v_option_exists THEN
    RAISE EXCEPTION 'Geçersiz anket seçeneği.';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.poll_votes pv
    WHERE pv.poll_id = p_poll_id
      AND pv.option_id = p_option_id
      AND pv.user_id = v_uid
  ) INTO v_already_voted;

  IF v_already_voted THEN
    DELETE FROM public.poll_votes
    WHERE poll_id = p_poll_id
      AND option_id = p_option_id
      AND user_id = v_uid;
  ELSE
    IF NOT v_poll.allow_multiple THEN
      DELETE FROM public.poll_votes
      WHERE poll_id = p_poll_id
        AND user_id = v_uid;
    END IF;
    INSERT INTO public.poll_votes (poll_id, option_id, user_id)
    VALUES (p_poll_id, p_option_id, v_uid)
    ON CONFLICT (poll_id, option_id, user_id) DO NOTHING;
  END IF;

  RETURN public.build_poll_summary(p_poll_id, v_uid);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_poll_voters(p_poll_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_poll public.polls%ROWTYPE;
  v_result jsonb := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Oturum açık değil.';
  END IF;

  IF NOT public.can_view_poll(p_poll_id, v_uid) THEN
    RAISE EXCEPTION 'Bu ankete erişim yetkiniz yok.';
  END IF;

  SELECT * INTO v_poll FROM public.polls WHERE id = p_poll_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Anket bulunamadı.';
  END IF;

  IF NOT v_poll.show_voters THEN
    RAISE EXCEPTION 'Bu ankette oy verenler gizli.';
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'option_id', po.id,
        'option_index', po.option_index,
        'label', po.label,
        'voters', COALESCE((
          SELECT jsonb_agg(
            jsonb_build_object(
              'id', pr.id,
              'username', pr.username,
              'display_name', pr.display_name,
              'avatar_url', pr.avatar_url,
              'avatar_color', pr.avatar_color,
              'member_number', pr.member_number
            )
            ORDER BY pv.created_at ASC
          )
          FROM public.poll_votes pv
          JOIN public.profiles pr ON pr.id = pv.user_id
          WHERE pv.poll_id = p_poll_id
            AND pv.option_id = po.id
        ), '[]'::jsonb)
      )
      ORDER BY po.option_index
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.poll_options po
  WHERE po.poll_id = p_poll_id;

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.can_view_poll(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_poll(text, text, text[], boolean, boolean, timestamptz, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_polls_summary(uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.vote_poll(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_poll_voters(uuid) TO authenticated;

-- 9. Realtime publication
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.poll_votes;
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;
