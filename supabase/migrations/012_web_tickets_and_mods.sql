-- Migration 012: Moderator Roles (osman, afsin, sefa), Support Tickets & Web Invites
-- Run this script once in your Supabase SQL Editor BEFORE releasing v1.0.18 / Web PWA.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Moderator column on profiles (strictly immutable by clients)
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS is_moderator boolean NOT NULL DEFAULT false;

UPDATE public.profiles
SET is_moderator = (lower(username) IN ('osman', 'afsin', 'sefa'));

CREATE OR REPLACE FUNCTION public.assign_profile_member_number()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.member_number IS NULL OR current_user IN ('anon', 'authenticated') THEN
    NEW.member_number := nextval('public.profiles_member_number_seq');
  END IF;
  IF current_user IN ('anon', 'authenticated') THEN
    NEW.is_moderator := false;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.protect_profile_immutable_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.username IS DISTINCT FROM OLD.username
       OR NEW.device_id IS DISTINCT FROM OLD.device_id
       OR NEW.identity_dh_pub IS DISTINCT FROM OLD.identity_dh_pub
       OR NEW.identity_sign_pub IS DISTINCT FROM OLD.identity_sign_pub
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.member_number IS DISTINCT FROM OLD.member_number
       OR NEW.is_moderator IS DISTINCT FROM OLD.is_moderator THEN
      RAISE EXCEPTION 'Immutable profile fields cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

GRANT SELECT (is_moderator) ON public.profiles TO authenticated;

CREATE OR REPLACE FUNCTION public.is_moderator(p_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    (SELECT p.is_moderator FROM public.profiles p WHERE p.id = p_user_id LIMIT 1),
    false
  );
$$;

REVOKE ALL ON FUNCTION public.is_moderator(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_moderator(uuid) TO authenticated;

-- 2. Support Tickets & Threaded Messages (Zero direct table access -> RPC only)
CREATE SEQUENCE IF NOT EXISTS public.support_tickets_number_seq
  AS integer
  START WITH 1
  INCREMENT BY 1;

CREATE TABLE IF NOT EXISTS public.support_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_number integer NOT NULL UNIQUE,
  ticket_code text NOT NULL UNIQUE,
  category text NOT NULL CHECK (
    category IN ('web_account', 'connection', 'account_access', 'bug_report', 'call_media', 'other')
  ),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'answered', 'closed')),
  subject text NOT NULL CHECK (char_length(trim(subject)) BETWEEN 3 AND 120),
  description text NOT NULL CHECK (char_length(trim(description)) BETWEEN 5 AND 2000),
  requested_username text CHECK (
    requested_username IS NULL OR requested_username ~ '^[a-z0-9_.]{3,24}$'
  ),
  contact_name text NOT NULL CHECK (char_length(trim(contact_name)) BETWEEN 2 AND 60),
  user_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  guest_token_hash text NOT NULL,
  assigned_mod_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.support_ticket_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_id uuid NOT NULL REFERENCES public.support_tickets(id) ON DELETE CASCADE,
  sender_user_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  sender_name text NOT NULL CHECK (char_length(trim(sender_name)) BETWEEN 1 AND 60),
  is_mod_reply boolean NOT NULL DEFAULT false,
  body text NOT NULL CHECK (char_length(trim(body)) BETWEEN 1 AND 2000),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_support_tickets_status_updated
  ON public.support_tickets (status, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_support_tickets_user_updated
  ON public.support_tickets (user_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_support_ticket_messages_ticket_created
  ON public.support_ticket_messages (ticket_id, created_at ASC);

ALTER TABLE public.support_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_ticket_messages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.support_tickets FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.support_ticket_messages FROM PUBLIC, anon, authenticated;

-- 3. Single-use Mod-issued Web Account Invites
CREATE TABLE IF NOT EXISTS public.web_account_invites (
  code_hash text PRIMARY KEY,
  code_hint text NOT NULL,
  ticket_id uuid REFERENCES public.support_tickets(id) ON DELETE SET NULL,
  allowed_username text CHECK (
    allowed_username IS NULL OR allowed_username ~ '^[a-z0-9_.]{3,24}$'
  ),
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  used_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  used_at timestamptz,
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '7 days'),
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.web_account_invites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.web_account_invites FROM PUBLIC, anon, authenticated;

-- 4. Parameterized SECURITY DEFINER RPCs (Zero Dynamic SQL)
CREATE OR REPLACE FUNCTION public.build_ticket_json(p_ticket public.support_tickets)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT jsonb_build_object(
    'id', p_ticket.id,
    'ticket_number', p_ticket.ticket_number,
    'ticket_code', p_ticket.ticket_code,
    'category', p_ticket.category,
    'status', p_ticket.status,
    'subject', p_ticket.subject,
    'description', p_ticket.description,
    'requested_username', p_ticket.requested_username,
    'contact_name', p_ticket.contact_name,
    'user_id', p_ticket.user_id,
    'assigned_mod_id', p_ticket.assigned_mod_id,
    'created_at', p_ticket.created_at,
    'updated_at', p_ticket.updated_at,
    'messages', COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'id', m.id,
            'sender_user_id', m.sender_user_id,
            'sender_name', m.sender_name,
            'is_mod_reply', m.is_mod_reply,
            'body', m.body,
            'created_at', m.created_at
          )
          ORDER BY m.created_at ASC
        )
        FROM public.support_ticket_messages m
        WHERE m.ticket_id = p_ticket.id
      ),
      '[]'::jsonb
    )
  );
$$;

REVOKE ALL ON FUNCTION public.build_ticket_json(public.support_tickets) FROM PUBLIC, anon, authenticated;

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
  IF v_cat NOT IN ('web_account', 'connection', 'account_access', 'bug_report', 'call_media', 'other') THEN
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

CREATE OR REPLACE FUNCTION public.get_guest_ticket(
  p_ticket_code text,
  p_access_code text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_code text := upper(trim(COALESCE(p_ticket_code, '')));
  v_access text := upper(trim(COALESCE(p_access_code, '')));
  v_hash text;
  v_ticket public.support_tickets;
BEGIN
  IF v_code = '' OR v_access = '' THEN
    RETURN NULL;
  END IF;
  v_hash := encode(digest(convert_to(v_access, 'UTF8'), 'sha256'), 'hex');
  SELECT * INTO v_ticket
  FROM public.support_tickets
  WHERE ticket_code = v_code
    AND guest_token_hash = v_hash
  LIMIT 1;

  IF v_ticket.id IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN public.build_ticket_json(v_ticket);
END;
$$;

CREATE OR REPLACE FUNCTION public.reply_guest_ticket(
  p_ticket_code text,
  p_access_code text,
  p_body text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_code text := upper(trim(COALESCE(p_ticket_code, '')));
  v_access text := upper(trim(COALESCE(p_access_code, '')));
  v_body text := trim(COALESCE(p_body, ''));
  v_hash text;
  v_ticket public.support_tickets;
BEGIN
  IF char_length(v_body) < 1 OR char_length(v_body) > 2000 THEN
    RAISE EXCEPTION 'Yanıt 1 ile 2000 karakter arasında olmalıdır.';
  END IF;
  v_hash := encode(digest(convert_to(v_access, 'UTF8'), 'sha256'), 'hex');
  SELECT * INTO v_ticket
  FROM public.support_tickets
  WHERE ticket_code = v_code AND guest_token_hash = v_hash
  LIMIT 1;

  IF v_ticket.id IS NULL THEN
    RAISE EXCEPTION 'Ticket kodu veya erişim kodu hatalı.';
  END IF;
  IF v_ticket.status = 'closed' THEN
    RAISE EXCEPTION 'Kapatılmış ticket yanıtlanamaz.';
  END IF;

  INSERT INTO public.support_ticket_messages (
    ticket_id, sender_user_id, sender_name, is_mod_reply, body
  )
  VALUES (
    v_ticket.id, NULL, v_ticket.contact_name, false, v_body
  );

  UPDATE public.support_tickets
  SET status = 'open',
      updated_at = now()
  WHERE id = v_ticket.id
  RETURNING * INTO v_ticket;

  RETURN public.build_ticket_json(v_ticket);
END;
$$;

CREATE OR REPLACE FUNCTION public.list_my_tickets()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    (
      SELECT jsonb_agg(public.build_ticket_json(t) ORDER BY t.updated_at DESC)
      FROM public.support_tickets t
      WHERE auth.uid() IS NOT NULL AND t.user_id = auth.uid()
    ),
    '[]'::jsonb
  );
$$;

CREATE OR REPLACE FUNCTION public.reply_my_ticket(
  p_ticket_id uuid,
  p_body text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_body text := trim(COALESCE(p_body, ''));
  v_ticket public.support_tickets;
  v_name text;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF char_length(v_body) < 1 OR char_length(v_body) > 2000 THEN
    RAISE EXCEPTION 'Yanıt 1 ile 2000 karakter arasında olmalıdır.';
  END IF;

  SELECT * INTO v_ticket
  FROM public.support_tickets
  WHERE id = p_ticket_id AND user_id = v_me
  LIMIT 1;

  IF v_ticket.id IS NULL THEN
    RAISE EXCEPTION 'Ticket bulunamadı.';
  END IF;
  IF v_ticket.status = 'closed' THEN
    RAISE EXCEPTION 'Kapatılmış ticket yanıtlanamaz.';
  END IF;

  SELECT COALESCE(NULLIF(trim(display_name), ''), username) INTO v_name
  FROM public.profiles WHERE id = v_me LIMIT 1;

  INSERT INTO public.support_ticket_messages (
    ticket_id, sender_user_id, sender_name, is_mod_reply, body
  )
  VALUES (
    v_ticket.id, v_me, COALESCE(v_name, v_ticket.contact_name), false, v_body
  );

  UPDATE public.support_tickets
  SET status = 'open',
      updated_at = now()
  WHERE id = v_ticket.id
  RETURNING * INTO v_ticket;

  RETURN public.build_ticket_json(v_ticket);
END;
$$;

CREATE OR REPLACE FUNCTION public.mod_list_tickets(
  p_status text DEFAULT NULL,
  p_category text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_status text := NULLIF(lower(trim(COALESCE(p_status, ''))), '');
  v_cat text := NULLIF(lower(trim(COALESCE(p_category, ''))), '');
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Moderatör yetkisi gereklidir.';
  END IF;

  RETURN COALESCE(
    (
      SELECT jsonb_agg(
        public.build_ticket_json(t)
        ORDER BY (t.status = 'closed') ASC, t.updated_at DESC
      )
      FROM public.support_tickets t
      WHERE (v_status IS NULL OR t.status = v_status)
        AND (v_cat IS NULL OR t.category = v_cat)
    ),
    '[]'::jsonb
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.mod_reply_ticket(
  p_ticket_id uuid,
  p_body text,
  p_new_status text DEFAULT 'answered'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_body text := trim(COALESCE(p_body, ''));
  v_status text := lower(trim(COALESCE(p_new_status, 'answered')));
  v_name text;
  v_ticket public.support_tickets;
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Moderatör yetkisi gereklidir.';
  END IF;
  IF char_length(v_body) < 1 OR char_length(v_body) > 2000 THEN
    RAISE EXCEPTION 'Yanıt 1 ile 2000 karakter arasında olmalıdır.';
  END IF;
  IF v_status NOT IN ('open', 'answered', 'closed') THEN
    RAISE EXCEPTION 'Geçersiz durum.';
  END IF;

  SELECT COALESCE(NULLIF(trim(display_name), ''), username) INTO v_name
  FROM public.profiles WHERE id = v_me LIMIT 1;

  INSERT INTO public.support_ticket_messages (
    ticket_id, sender_user_id, sender_name, is_mod_reply, body
  )
  VALUES (
    p_ticket_id, v_me, COALESCE(v_name, 'Moderatör'), true, v_body
  );

  UPDATE public.support_tickets
  SET status = v_status,
      assigned_mod_id = v_me,
      updated_at = now()
  WHERE id = p_ticket_id
  RETURNING * INTO v_ticket;

  IF v_ticket.id IS NULL THEN
    RAISE EXCEPTION 'Ticket bulunamadı.';
  END IF;

  RETURN public.build_ticket_json(v_ticket);
END;
$$;

CREATE OR REPLACE FUNCTION public.mod_update_ticket_status(
  p_ticket_id uuid,
  p_status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_status text := lower(trim(COALESCE(p_status, '')));
  v_ticket public.support_tickets;
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Moderatör yetkisi gereklidir.';
  END IF;
  IF v_status NOT IN ('open', 'answered', 'closed') THEN
    RAISE EXCEPTION 'Geçersiz durum.';
  END IF;

  UPDATE public.support_tickets
  SET status = v_status,
      assigned_mod_id = COALESCE(assigned_mod_id, v_me),
      updated_at = now()
  WHERE id = p_ticket_id
  RETURNING * INTO v_ticket;

  IF v_ticket.id IS NULL THEN
    RAISE EXCEPTION 'Ticket bulunamadı.';
  END IF;

  RETURN public.build_ticket_json(v_ticket);
END;
$$;

CREATE OR REPLACE FUNCTION public.mod_issue_web_invite(
  p_ticket_id uuid,
  p_allowed_username text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_uname text := NULLIF(lower(trim(COALESCE(p_allowed_username, ''))), '');
  v_code text;
  v_hash text;
  v_mod_name text;
  v_ticket public.support_tickets;
  v_reply text;
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Moderatör yetkisi gereklidir.';
  END IF;
  IF v_uname IS NOT NULL AND v_uname !~ '^[a-z0-9_.]{3,24}$' THEN
    RAISE EXCEPTION 'Kullanıcı adı 3-24 karakter (küçük harf, rakam, _, .) olmalıdır.';
  END IF;

  SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id LIMIT 1;
  IF v_ticket.id IS NULL THEN
    RAISE EXCEPTION 'Ticket bulunamadı.';
  END IF;

  IF v_uname IS NULL THEN
    v_uname := v_ticket.requested_username;
  END IF;

  v_code := 'EKIP-' || upper(encode(gen_random_bytes(4), 'hex'));
  v_hash := encode(digest(convert_to(v_code, 'UTF8'), 'sha256'), 'hex');

  INSERT INTO public.web_account_invites (
    code_hash, code_hint, ticket_id, allowed_username, created_by
  )
  VALUES (
    v_hash, right(v_code, 4), p_ticket_id, v_uname, v_me
  );

  SELECT COALESCE(NULLIF(trim(display_name), ''), username) INTO v_mod_name
  FROM public.profiles WHERE id = v_me LIMIT 1;

  v_reply := 'Web hesap talebiniz onaylandı. Tek kullanımlık davet kodunuz (7 gün geçerli): '
    || v_code
    || CASE
         WHEN v_uname IS NOT NULL THEN E'\nBelirlenen kullanıcı adı: @' || v_uname
         ELSE ''
       END
    || E'\nGiriş ekranındaki "Mod Davet Kodun Var mı?" bölümünden kendi şifrenizle hesabınızı oluşturabilirsiniz.';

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
    'invite_code', v_code,
    'allowed_username', v_uname,
    'ticket', public.build_ticket_json(v_ticket)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.validate_web_invite(
  p_code text,
  p_username text
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_code text := upper(trim(COALESCE(p_code, '')));
  v_uname text := lower(trim(COALESCE(p_username, '')));
  v_hash text;
BEGIN
  IF v_code = '' OR v_uname !~ '^[a-z0-9_.]{3,24}$' THEN
    RETURN false;
  END IF;
  v_hash := encode(digest(convert_to(v_code, 'UTF8'), 'sha256'), 'hex');
  RETURN EXISTS (
    SELECT 1
    FROM public.web_account_invites i
    WHERE i.code_hash = v_hash
      AND i.used_at IS NULL
      AND i.expires_at > now()
      AND (i.allowed_username IS NULL OR i.allowed_username = v_uname)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.consume_web_invite(p_code text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_code text := upper(trim(COALESCE(p_code, '')));
  v_hash text;
  v_uname text;
  v_updated integer;
BEGIN
  IF v_me IS NULL OR v_code = '' THEN
    RETURN false;
  END IF;

  SELECT username INTO v_uname FROM public.profiles WHERE id = v_me LIMIT 1;
  v_hash := encode(digest(convert_to(v_code, 'UTF8'), 'sha256'), 'hex');

  UPDATE public.web_account_invites
  SET used_by = v_me,
      used_at = now()
  WHERE code_hash = v_hash
    AND used_at IS NULL
    AND expires_at > now()
    AND (allowed_username IS NULL OR allowed_username = lower(COALESCE(v_uname, '')));

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated = 1;
END;
$$;

REVOKE ALL ON FUNCTION public.create_support_ticket(text, text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_guest_ticket(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reply_guest_ticket(text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.list_my_tickets() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reply_my_ticket(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.mod_list_tickets(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.mod_reply_ticket(uuid, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.mod_update_ticket_status(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.mod_issue_web_invite(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.validate_web_invite(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.consume_web_invite(text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.create_support_ticket(text, text, text, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_guest_ticket(text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reply_guest_ticket(text, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_my_tickets() TO authenticated;
GRANT EXECUTE ON FUNCTION public.reply_my_ticket(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mod_list_tickets(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mod_reply_ticket(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mod_update_ticket_status(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mod_issue_web_invite(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.validate_web_invite(text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_web_invite(text) TO authenticated;
