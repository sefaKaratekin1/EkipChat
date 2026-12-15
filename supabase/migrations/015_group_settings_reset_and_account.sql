-- Migration 015: Fix "Benden Sil" RLS/GRANT, Conversation Delete/Hide,
-- Group Avatars & Granular Group Settings, Ticket Password Reset, and Account Deletion Grants.

-- 1. Fix "Benden Sil" 42501 permission denied on upsert (missing UPDATE grant + policy)
DROP POLICY IF EXISTS "hidden_update_own" ON public.message_hidden_for_users;
CREATE POLICY "hidden_update_own" ON public.message_hidden_for_users
  FOR UPDATE TO authenticated
  USING ((select auth.uid()) = user_id)
  WITH CHECK ((select auth.uid()) = user_id);

GRANT UPDATE ON public.message_hidden_for_users TO authenticated;

-- 2. Conversation Delete ("Sohbet Silme") / Clear History
ALTER TABLE public.conversation_members
  ADD COLUMN IF NOT EXISTS hidden_at timestamptz,
  ADD COLUMN IF NOT EXISTS cleared_before_at timestamptz;

CREATE OR REPLACE FUNCTION public.delete_conversation_for_me(p_conv_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_now timestamptz := now();
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.is_conversation_member(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Not a member of this conversation';
  END IF;

  UPDATE public.conversation_members
  SET hidden_at = v_now,
      cleared_before_at = v_now,
      last_read_at = GREATEST(last_read_at, v_now)
  WHERE conversation_id = p_conv_id
    AND user_id = v_me;
END;
$$;

CREATE OR REPLACE FUNCTION public.unhide_conversation_for_me(p_conv_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  UPDATE public.conversation_members
  SET hidden_at = NULL
  WHERE conversation_id = p_conv_id
    AND user_id = v_me;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_or_get_dm(p_peer_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_existing uuid;
  v_conv_id uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_peer_id IS NULL OR p_peer_id = v_me THEN
    RAISE EXCEPTION 'Invalid peer user';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_peer_id) THEN
    RAISE EXCEPTION 'Peer user not found';
  END IF;

  SELECT c.id INTO v_existing
  FROM public.conversations c
  JOIN public.conversation_members m1 ON m1.conversation_id = c.id AND m1.user_id = v_me
  JOIN public.conversation_members m2 ON m2.conversation_id = c.id AND m2.user_id = p_peer_id
  WHERE c.is_group = false
  LIMIT 1;

  IF v_existing IS NOT NULL THEN
    UPDATE public.conversation_members
    SET hidden_at = NULL
    WHERE conversation_id = v_existing
      AND user_id = v_me;
    RETURN v_existing;
  END IF;

  INSERT INTO public.conversations (is_group, created_by)
  VALUES (false, v_me)
  RETURNING id INTO v_conv_id;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES
    (v_conv_id, v_me, 'admin'),
    (v_conv_id, p_peer_id, 'admin');

  RETURN v_conv_id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_conversation_for_me(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_conversation_for_me(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.unhide_conversation_for_me(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.unhide_conversation_for_me(uuid) TO authenticated;

-- 3. Group Avatar & Granular Group Settings
ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS avatar_url text,
  ADD COLUMN IF NOT EXISTS allow_member_name_edit boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS allow_member_desc_edit boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS allow_member_avatar_edit boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS allow_member_add_users boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.update_group_settings(
  p_conv_id uuid,
  p_allow_member_name_edit boolean DEFAULT NULL,
  p_allow_member_desc_edit boolean DEFAULT NULL,
  p_allow_member_avatar_edit boolean DEFAULT NULL,
  p_allow_member_add_users boolean DEFAULT NULL
)
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_row public.conversations;
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_admin(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Bu ayarları yalnızca grup yöneticileri değiştirebilir.';
  END IF;

  UPDATE public.conversations
  SET allow_member_name_edit = COALESCE(p_allow_member_name_edit, allow_member_name_edit),
      allow_member_desc_edit = COALESCE(p_allow_member_desc_edit, allow_member_desc_edit),
      allow_member_avatar_edit = COALESCE(p_allow_member_avatar_edit, allow_member_avatar_edit),
      allow_member_add_users = COALESCE(p_allow_member_add_users, allow_member_add_users),
      updated_at = now()
  WHERE id = p_conv_id
    AND is_group = true
  RETURNING * INTO v_row;

  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'Grup bulunamadı.';
  END IF;

  RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_group_details(
  p_conv_id uuid,
  p_title text DEFAULT NULL,
  p_description text DEFAULT NULL,
  p_avatar_color text DEFAULT NULL,
  p_avatar_url text DEFAULT NULL,
  p_clear_avatar boolean DEFAULT false
)
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_conv public.conversations;
  v_is_admin boolean;
  v_new_title text;
  v_new_desc text;
  v_new_color text;
  v_new_avatar_url text;
  v_title_changed boolean := false;
  v_desc_changed boolean := false;
  v_avatar_changed boolean := false;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.is_conversation_member(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Bu grubun üyesi değilsiniz.';
  END IF;
  IF public.is_user_restricted_in_conversation(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Susturulmuş veya yasaklı üyeler grup bilgilerini düzenleyemez.';
  END IF;

  SELECT * INTO v_conv
  FROM public.conversations
  WHERE id = p_conv_id AND is_group = true
  LIMIT 1;

  IF v_conv.id IS NULL THEN
    RAISE EXCEPTION 'Grup bulunamadı.';
  END IF;

  v_is_admin := public.is_conversation_admin(p_conv_id, v_me);

  IF p_title IS NOT NULL THEN
    v_new_title := trim(p_title);
    IF v_new_title = '' THEN
      RAISE EXCEPTION 'Grup adı boş olamaz.';
    END IF;
    v_title_changed := (v_new_title IS DISTINCT FROM v_conv.title);
  ELSE
    v_new_title := v_conv.title;
  END IF;

  IF p_description IS NOT NULL THEN
    v_new_desc := trim(p_description);
    v_desc_changed := (v_new_desc IS DISTINCT FROM v_conv.description);
  ELSE
    v_new_desc := v_conv.description;
  END IF;

  IF p_avatar_color IS NOT NULL THEN
    v_new_color := trim(p_avatar_color);
    IF v_new_color IS DISTINCT FROM v_conv.avatar_color THEN
      v_avatar_changed := true;
    END IF;
  ELSE
    v_new_color := v_conv.avatar_color;
  END IF;

  IF p_clear_avatar THEN
    v_new_avatar_url := NULL;
    IF v_conv.avatar_url IS NOT NULL THEN
      v_avatar_changed := true;
    END IF;
  ELSIF p_avatar_url IS NOT NULL THEN
    v_new_avatar_url := NULLIF(trim(p_avatar_url), '');
    IF v_new_avatar_url IS DISTINCT FROM v_conv.avatar_url THEN
      v_avatar_changed := true;
    END IF;
  ELSE
    v_new_avatar_url := v_conv.avatar_url;
  END IF;

  IF v_title_changed AND NOT (v_is_admin OR v_conv.allow_member_name_edit) THEN
    RAISE EXCEPTION 'Grup ismini yalnızca yöneticiler değiştirebilir.';
  END IF;
  IF v_desc_changed AND NOT (v_is_admin OR v_conv.allow_member_desc_edit) THEN
    RAISE EXCEPTION 'Grup açıklamasını yalnızca yöneticiler değiştirebilir.';
  END IF;
  IF v_avatar_changed AND NOT (v_is_admin OR v_conv.allow_member_avatar_edit) THEN
    RAISE EXCEPTION 'Grup avatarını yalnızca yöneticiler değiştirebilir.';
  END IF;

  UPDATE public.conversations
  SET title = v_new_title,
      description = v_new_desc,
      avatar_color = v_new_color,
      avatar_url = v_new_avatar_url,
      updated_at = now()
  WHERE id = p_conv_id
  RETURNING * INTO v_conv;

  RETURN v_conv;
END;
$$;

DROP POLICY IF EXISTS "members_insert_admin" ON public.conversation_members;
CREATE POLICY "members_insert_admin" ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM public.conversations c
      WHERE c.id = conversation_members.conversation_id
        AND c.is_group = true
        AND (
          public.is_conversation_admin(c.id)
          OR (
            c.allow_member_add_users = true
            AND public.is_conversation_member(c.id)
            AND NOT public.is_user_restricted_in_conversation(c.id)
            AND conversation_members.role = 'member'
          )
        )
    )
  );

CREATE OR REPLACE FUNCTION public.bump_conversation_epoch(p_conv_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_new_epoch integer;
  v_allowed boolean := false;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.conversations c
    WHERE c.id = p_conv_id
      AND (
        public.is_conversation_admin(c.id, v_me)
        OR (
          c.is_group = true
          AND c.allow_member_add_users = true
          AND public.is_conversation_member(c.id, v_me)
          AND NOT public.is_user_restricted_in_conversation(c.id, v_me)
        )
      )
  ) INTO v_allowed;

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'Only authorized members can rotate conversation epoch';
  END IF;

  UPDATE public.conversations
  SET current_epoch = current_epoch + 1,
      updated_at = now()
  WHERE id = p_conv_id
  RETURNING current_epoch INTO v_new_epoch;

  IF v_new_epoch IS NULL THEN
    RAISE EXCEPTION 'Conversation not found';
  END IF;

  RETURN v_new_epoch;
END;
$$;

DROP POLICY IF EXISTS "envelopes_insert_member" ON public.conversation_key_envelopes;
CREATE POLICY "envelopes_insert_member" ON public.conversation_key_envelopes
  FOR INSERT TO authenticated
  WITH CHECK (
    (select auth.uid()) = sender_id
    AND public.is_conversation_member(conversation_id)
    AND public.is_conversation_member(conversation_id, recipient_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND (
      public.is_conversation_admin(conversation_id)
      OR epoch = 1
      OR EXISTS (
        SELECT 1
        FROM public.conversations c
        WHERE c.id = conversation_key_envelopes.conversation_id
          AND c.is_group = true
          AND c.allow_member_add_users = true
      )
    )
  );

REVOKE ALL ON FUNCTION public.update_group_settings(uuid, boolean, boolean, boolean, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_group_settings(uuid, boolean, boolean, boolean, boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.update_group_details(uuid, text, text, text, text, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_group_details(uuid, text, text, text, text, boolean) TO authenticated;

-- 4. Ticket-Based Password Reset + Single-Use Account-Bound Codes + Account Deletion Grants
DO $$
DECLARE
  v_cname text;
BEGIN
  FOR v_cname IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.support_tickets'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%category%'
  LOOP
    EXECUTE format('ALTER TABLE public.support_tickets DROP CONSTRAINT IF EXISTS %I', v_cname);
  END LOOP;
END $$;

ALTER TABLE public.support_tickets
  ADD CONSTRAINT support_tickets_category_check CHECK (
    category IN (
      'web_account',
      'password_reset',
      'connection',
      'account_access',
      'bug_report',
      'call_media',
      'other'
    )
  );

CREATE OR REPLACE FUNCTION public.create_support_ticket(
  p_category text,
  p_subject text,
  p_description text,
  p_contact_name text,
  p_requested_username text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_cat text := lower(trim(COALESCE(p_category, '')));
  v_subj text := trim(COALESCE(p_subject, ''));
  v_desc text := trim(COALESCE(p_description, ''));
  v_contact text := trim(COALESCE(p_contact_name, ''));
  v_req_user text := NULLIF(lower(trim(COALESCE(p_requested_username, ''))), '');
  v_num integer;
  v_code text;
  v_access text;
  v_hash text;
  v_recent integer;
  v_ticket public.support_tickets;
BEGIN
  IF v_cat NOT IN (
    'web_account',
    'password_reset',
    'connection',
    'account_access',
    'bug_report',
    'call_media',
    'other'
  ) THEN
    RAISE EXCEPTION 'Geçersiz ticket konusu.';
  END IF;
  IF char_length(v_subj) < 3 OR char_length(v_subj) > 120 THEN
    RAISE EXCEPTION 'Konu başlığı 3 ile 120 karakter arasında olmalıdır.';
  END IF;
  IF char_length(v_desc) < 5 OR char_length(v_desc) > 2000 THEN
    RAISE EXCEPTION 'Açıklama 5 ile 2000 karakter arasında olmalıdır.';
  END IF;

  IF v_me IS NOT NULL THEN
    SELECT COALESCE(NULLIF(trim(display_name), ''), username) INTO v_contact
    FROM public.profiles WHERE id = v_me LIMIT 1;
    v_contact := COALESCE(v_contact, 'Kullanıcı');
    SELECT count(*) INTO v_recent
    FROM public.support_tickets
    WHERE user_id = v_me AND created_at > now() - interval '10 minutes';
    IF v_recent >= 3 THEN
      RAISE EXCEPTION 'Çok fazla ticket açtınız. Lütfen birkaç dakika bekleyin.';
    END IF;
  ELSE
    IF char_length(v_contact) < 2 OR char_length(v_contact) > 60 THEN
      RAISE EXCEPTION 'İsim veya iletişim bilgisi 2 ile 60 karakter arasında olmalıdır.';
    END IF;
    SELECT count(*) INTO v_recent
    FROM public.support_tickets
    WHERE user_id IS NULL AND created_at > now() - interval '10 minutes';
    IF v_recent >= 5 THEN
      RAISE EXCEPTION 'Şu anda çok fazla misafir talebi var. Lütfen biraz sonra tekrar deneyin.';
    END IF;
  END IF;

  IF v_req_user IS NOT NULL AND v_req_user !~ '^[a-z0-9_.]{3,24}$' THEN
    RAISE EXCEPTION 'İstenen kullanıcı adı 3-24 karakter (küçük harf, rakam, _, .) olmalıdır.';
  END IF;

  v_num := nextval('public.support_tickets_number_seq');
  v_code := 'TKT-' || lpad(v_num::text, 4, '0');
  v_access := upper(encode(gen_random_bytes(6), 'hex'));
  v_hash := encode(digest(convert_to(v_access, 'UTF8'), 'sha256'), 'hex');

  INSERT INTO public.support_tickets (
    ticket_number, ticket_code, category, status,
    subject, description, requested_username, contact_name,
    user_id, guest_token_hash
  )
  VALUES (
    v_num, v_code, v_cat, 'open',
    v_subj, v_desc, v_req_user, v_contact,
    v_me, v_hash
  )
  RETURNING * INTO v_ticket;

  RETURN jsonb_build_object(
    'ticket', public.build_ticket_json(v_ticket),
    'access_code', v_access
  );
END;
$$;

CREATE TABLE IF NOT EXISTS public.password_reset_codes (
  code_hash text PRIMARY KEY,
  code_hint text NOT NULL,
  ticket_id uuid REFERENCES public.support_tickets(id) ON DELETE SET NULL,
  target_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  target_username text NOT NULL CHECK (target_username ~ '^[a-z0-9_.]{3,24}$'),
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  used_at timestamptz,
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '24 hours'),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_password_reset_codes_user_created
  ON public.password_reset_codes (target_user_id, created_at DESC);

ALTER TABLE public.password_reset_codes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.password_reset_codes FROM PUBLIC, anon, authenticated;

-- Least-privilege grants required by Edge Functions using service_role
GRANT SELECT, UPDATE ON public.password_reset_codes TO service_role;
GRANT SELECT, UPDATE ON public.profiles TO service_role;
GRANT SELECT, INSERT, UPDATE ON public.user_key_vaults TO service_role;
GRANT DELETE ON public.user_push_tokens TO service_role;

CREATE OR REPLACE FUNCTION public.mod_issue_password_reset_code(
  p_ticket_id uuid,
  p_target_username text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_uname text := NULLIF(lower(trim(COALESCE(p_target_username, ''))), '');
  v_ticket public.support_tickets;
  v_target_user_id uuid;
  v_code text;
  v_hash text;
  v_mod_name text;
  v_reply text;
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Moderatör yetkisi gereklidir.';
  END IF;

  SELECT * INTO v_ticket
  FROM public.support_tickets
  WHERE id = p_ticket_id
  LIMIT 1;

  IF v_ticket.id IS NULL THEN
    RAISE EXCEPTION 'Ticket bulunamadı.';
  END IF;

  IF v_uname IS NULL THEN
    v_uname := v_ticket.requested_username;
  END IF;

  IF v_uname IS NULL OR v_uname !~ '^[a-z0-9_.]{3,24}$' THEN
    RAISE EXCEPTION 'Geçerli bir hedef kullanıcı adı girin (3-24 karakter, küçük harf/rakam/_/.).';
  END IF;

  SELECT id INTO v_target_user_id
  FROM public.profiles
  WHERE lower(username) = v_uname
  LIMIT 1;

  IF v_target_user_id IS NULL THEN
    RAISE EXCEPTION '@% kullanıcı adına sahip bir hesap bulunamadı.', v_uname;
  END IF;

  -- Invalidate prior active unused codes for this user so only the newest code works
  UPDATE public.password_reset_codes
  SET expires_at = now()
  WHERE target_user_id = v_target_user_id
    AND used_at IS NULL
    AND expires_at > now();

  v_code := 'RST-' || upper(encode(gen_random_bytes(4), 'hex'));
  v_hash := encode(digest(convert_to(v_code, 'UTF8'), 'sha256'), 'hex');

  INSERT INTO public.password_reset_codes (
    code_hash, code_hint, ticket_id, target_user_id, target_username, created_by
  )
  VALUES (
    v_hash, right(v_code, 4), p_ticket_id, v_target_user_id, v_uname, v_me
  );

  SELECT COALESCE(NULLIF(trim(display_name), ''), username) INTO v_mod_name
  FROM public.profiles WHERE id = v_me LIMIT 1;

  v_reply := 'Şifre sıfırlama talebiniz onaylandı. Yalnızca @' || v_uname || ' hesabı için tek kullanımlık geçici kodunuz (24 saat geçerli): '
    || v_code
    || E'\nGiriş ekranındaki "Şifremi Unuttum" -> "Moderatör tarafından verilen bir koda mı sahipsiniz?" adımından kullanıcı adınız ve bu kod ile yeni şifrenizi belirleyebilirsiniz.';

  INSERT INTO public.support_ticket_messages (
    ticket_id, sender_user_id, sender_name, is_mod_reply, body
  )
  VALUES (
    p_ticket_id, v_me, COALESCE(v_mod_name, 'Moderatör'), true, v_reply
  );

  UPDATE public.support_tickets
  SET status = 'answered',
      assigned_mod_id = v_me,
      updated_at = now()
  WHERE id = p_ticket_id
  RETURNING * INTO v_ticket;

  RETURN jsonb_build_object(
    'reset_code', v_code,
    'target_username', v_uname,
    'ticket', public.build_ticket_json(v_ticket)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.mod_issue_password_reset_code(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_issue_password_reset_code(uuid, text) TO authenticated;
