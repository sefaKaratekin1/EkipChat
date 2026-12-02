-- EkipChat Initial Schema (Zero-Knowledge E2EE + Realtime + Encrypted Media)
-- Run this script once in your Supabase SQL Editor.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Profiles (username-first identity + public E2EE keys)
CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  username text NOT NULL UNIQUE CHECK (username ~ '^[a-z0-9_.]{3,24}$'),
  display_name text NOT NULL CHECK (char_length(trim(display_name)) BETWEEN 1 AND 48),
  bio text NOT NULL DEFAULT '' CHECK (char_length(bio) <= 160),
  avatar_color text NOT NULL DEFAULT '#007AFF',
  avatar_url text,
  device_id text,
  identity_dh_pub text NOT NULL,
  identity_sign_pub text NOT NULL,
  vault_salt text NOT NULL,
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_profiles_username ON public.profiles (username);
CREATE UNIQUE INDEX IF NOT EXISTS idx_profiles_device_id_unique
  ON public.profiles (device_id)
  WHERE device_id IS NOT NULL;

-- 2. Zero-Knowledge Encrypted Private Key Vault
CREATE TABLE IF NOT EXISTS public.user_key_vaults (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  encrypted_bundle text NOT NULL,
  nonce text NOT NULL,
  kdf_iterations integer NOT NULL DEFAULT 120000,
  version integer NOT NULL DEFAULT 1,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 3. Conversations (1-1 DM and Group Chats)
CREATE TABLE IF NOT EXISTS public.conversations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  is_group boolean NOT NULL DEFAULT false,
  title text,
  description text NOT NULL DEFAULT '',
  avatar_color text NOT NULL DEFAULT '#007AFF',
  current_epoch integer NOT NULL DEFAULT 1,
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 4. Conversation Members
CREATE TABLE IF NOT EXISTS public.conversation_members (
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  role text NOT NULL DEFAULT 'member' CHECK (role IN ('admin', 'member')),
  last_read_at timestamptz NOT NULL DEFAULT now(),
  joined_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (conversation_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_conv_members_user ON public.conversation_members (user_id, conversation_id);

-- 5. E2EE Conversation Epoch Key Envelopes (per member per epoch)
CREATE TABLE IF NOT EXISTS public.conversation_key_envelopes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  epoch integer NOT NULL,
  recipient_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  sender_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  sender_dh_pub text NOT NULL,
  encrypted_epoch_key text NOT NULL,
  nonce text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (conversation_id, epoch, recipient_id)
);

CREATE INDEX IF NOT EXISTS idx_key_envelopes_lookup
  ON public.conversation_key_envelopes (conversation_id, recipient_id, epoch);

-- 6. End-to-End Encrypted Messages
CREATE TABLE IF NOT EXISTS public.messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  sender_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  epoch integer NOT NULL DEFAULT 1,
  message_type text NOT NULL DEFAULT 'text'
    CHECK (message_type IN ('text', 'image', 'file', 'audio', 'system', 'call')),
  ciphertext text NOT NULL,
  nonce text NOT NULL,
  msg_salt text NOT NULL,
  signature text NOT NULL,
  reply_to_id uuid REFERENCES public.messages(id) ON DELETE SET NULL,
  edited_at timestamptz,
  is_deleted boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_messages_conv_time
  ON public.messages (conversation_id, created_at DESC);

-- 7. Call History / Signaling Logs
CREATE TABLE IF NOT EXISTS public.call_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  initiator_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  is_video boolean NOT NULL DEFAULT false,
  status text NOT NULL DEFAULT 'ringing'
    CHECK (status IN ('ringing', 'active', 'ended', 'missed', 'declined')),
  participant_ids uuid[] NOT NULL DEFAULT '{}',
  started_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz
);

CREATE INDEX IF NOT EXISTS idx_call_logs_conv ON public.call_logs (conversation_id, started_at DESC);

-- Helper trigger to update conversations.updated_at on new messages
CREATE OR REPLACE FUNCTION public.touch_conversation_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.conversations
  SET updated_at = now()
  WHERE id = NEW.conversation_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_messages_touch_conv ON public.messages;
CREATE TRIGGER trg_messages_touch_conv
  AFTER INSERT ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.touch_conversation_updated_at();

-- SECURITY DEFINER RLS helpers (prevents recursive policy evaluation)
CREATE OR REPLACE FUNCTION public.is_conversation_member(
  p_conv_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.conversation_members
    WHERE conversation_id = p_conv_id
      AND user_id = p_user_id
  );
$$;

CREATE OR REPLACE FUNCTION public.is_conversation_admin(
  p_conv_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.conversation_members
    WHERE conversation_id = p_conv_id
      AND user_id = p_user_id
      AND role = 'admin'
  );
$$;

-- Pre-login helper RPCs (no sensitive secrets exposed)
CREATE OR REPLACE FUNCTION public.is_username_available(p_username text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT NOT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE username = lower(trim(p_username))
  );
$$;

CREATE OR REPLACE FUNCTION public.can_register_device(p_device_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_device_id IS NULL OR char_length(trim(p_device_id)) < 8 THEN false
    ELSE NOT EXISTS (
      SELECT 1
      FROM public.profiles
      WHERE device_id = trim(p_device_id)
    )
  END;
$$;

CREATE OR REPLACE FUNCTION public.get_vault_salt(p_username text)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT vault_salt
  FROM public.profiles
  WHERE username = lower(trim(p_username))
  LIMIT 1;
$$;

-- Atomic 1-to-1 DM creation or lookup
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

  SELECT c.id INTO v_existing
  FROM public.conversations c
  JOIN public.conversation_members m1 ON m1.conversation_id = c.id AND m1.user_id = v_me
  JOIN public.conversation_members m2 ON m2.conversation_id = c.id AND m2.user_id = p_peer_id
  WHERE c.is_group = false
  LIMIT 1;

  IF v_existing IS NOT NULL THEN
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

-- Atomic group creation
CREATE OR REPLACE FUNCTION public.create_group_conversation(
  p_title text,
  p_member_ids uuid[],
  p_description text DEFAULT '',
  p_avatar_color text DEFAULT '#007AFF'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_conv_id uuid;
  v_uid uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF char_length(trim(COALESCE(p_title, ''))) < 1 THEN
    RAISE EXCEPTION 'Group title is required';
  END IF;

  INSERT INTO public.conversations (is_group, title, description, avatar_color, created_by)
  VALUES (true, trim(p_title), COALESCE(p_description, ''), COALESCE(p_avatar_color, '#007AFF'), v_me)
  RETURNING id INTO v_conv_id;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (v_conv_id, v_me, 'admin')
  ON CONFLICT DO NOTHING;

  IF p_member_ids IS NOT NULL THEN
    FOREACH v_uid IN ARRAY p_member_ids LOOP
      IF v_uid IS NOT NULL AND v_uid <> v_me THEN
        INSERT INTO public.conversation_members (conversation_id, user_id, role)
        VALUES (v_conv_id, v_uid, 'member')
        ON CONFLICT DO NOTHING;
      END IF;
    END LOOP;
  END IF;

  RETURN v_conv_id;
END;
$$;

-- Atomic epoch rotation when group membership changes
CREATE OR REPLACE FUNCTION public.bump_conversation_epoch(p_conv_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_new_epoch integer;
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_member(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  UPDATE public.conversations
  SET current_epoch = current_epoch + 1,
      updated_at = now()
  WHERE id = p_conv_id
  RETURNING current_epoch INTO v_new_epoch;

  RETURN v_new_epoch;
END;
$$;

-- Enable Row Level Security
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_key_vaults ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversation_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversation_key_envelopes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.call_logs ENABLE ROW LEVEL SECURITY;

-- Profiles policies
DROP POLICY IF EXISTS "profiles_select_authenticated" ON public.profiles;
CREATE POLICY "profiles_select_authenticated" ON public.profiles
  FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;
CREATE POLICY "profiles_insert_own" ON public.profiles
  FOR INSERT TO authenticated WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
  FOR UPDATE TO authenticated USING (auth.uid() = id) WITH CHECK (auth.uid() = id);

-- Key vault policies (strictly owner-only)
DROP POLICY IF EXISTS "vault_select_own" ON public.user_key_vaults;
CREATE POLICY "vault_select_own" ON public.user_key_vaults
  FOR SELECT TO authenticated USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "vault_insert_own" ON public.user_key_vaults;
CREATE POLICY "vault_insert_own" ON public.user_key_vaults
  FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "vault_update_own" ON public.user_key_vaults;
CREATE POLICY "vault_update_own" ON public.user_key_vaults
  FOR UPDATE TO authenticated USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- Conversations policies
DROP POLICY IF EXISTS "conversations_select_member" ON public.conversations;
CREATE POLICY "conversations_select_member" ON public.conversations
  FOR SELECT TO authenticated USING (public.is_conversation_member(id));

DROP POLICY IF EXISTS "conversations_insert_auth" ON public.conversations;
CREATE POLICY "conversations_insert_auth" ON public.conversations
  FOR INSERT TO authenticated WITH CHECK (auth.uid() = created_by);

DROP POLICY IF EXISTS "conversations_update_admin" ON public.conversations;
CREATE POLICY "conversations_update_admin" ON public.conversations
  FOR UPDATE TO authenticated
  USING (public.is_conversation_admin(id))
  WITH CHECK (public.is_conversation_admin(id));

-- Conversation members policies
DROP POLICY IF EXISTS "members_select_conv" ON public.conversation_members;
CREATE POLICY "members_select_conv" ON public.conversation_members
  FOR SELECT TO authenticated USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "members_insert_admin" ON public.conversation_members;
CREATE POLICY "members_insert_admin" ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (public.is_conversation_admin(conversation_id));

DROP POLICY IF EXISTS "members_update_self_or_admin" ON public.conversation_members;
CREATE POLICY "members_update_self_or_admin" ON public.conversation_members
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id OR public.is_conversation_admin(conversation_id))
  WITH CHECK (auth.uid() = user_id OR public.is_conversation_admin(conversation_id));

DROP POLICY IF EXISTS "members_delete_self_or_admin" ON public.conversation_members;
CREATE POLICY "members_delete_self_or_admin" ON public.conversation_members
  FOR DELETE TO authenticated
  USING (auth.uid() = user_id OR public.is_conversation_admin(conversation_id));

-- Key envelopes policies
DROP POLICY IF EXISTS "envelopes_select_recipient" ON public.conversation_key_envelopes;
CREATE POLICY "envelopes_select_recipient" ON public.conversation_key_envelopes
  FOR SELECT TO authenticated
  USING (
    (auth.uid() = recipient_id OR auth.uid() = sender_id)
    AND public.is_conversation_member(conversation_id)
  );

DROP POLICY IF EXISTS "envelopes_insert_member" ON public.conversation_key_envelopes;
CREATE POLICY "envelopes_insert_member" ON public.conversation_key_envelopes
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = sender_id AND public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "envelopes_update_member" ON public.conversation_key_envelopes;
CREATE POLICY "envelopes_update_member" ON public.conversation_key_envelopes
  FOR UPDATE TO authenticated
  USING (auth.uid() = sender_id AND public.is_conversation_member(conversation_id))
  WITH CHECK (auth.uid() = sender_id AND public.is_conversation_member(conversation_id));

-- Messages policies
DROP POLICY IF EXISTS "messages_select_member" ON public.messages;
CREATE POLICY "messages_select_member" ON public.messages
  FOR SELECT TO authenticated USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "messages_insert_member" ON public.messages;
CREATE POLICY "messages_insert_member" ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = sender_id AND public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "messages_update_sender" ON public.messages;
CREATE POLICY "messages_update_sender" ON public.messages
  FOR UPDATE TO authenticated
  USING (auth.uid() = sender_id AND public.is_conversation_member(conversation_id))
  WITH CHECK (auth.uid() = sender_id AND public.is_conversation_member(conversation_id));

-- Call logs policies
DROP POLICY IF EXISTS "calls_select_member" ON public.call_logs;
CREATE POLICY "calls_select_member" ON public.call_logs
  FOR SELECT TO authenticated USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "calls_insert_member" ON public.call_logs;
CREATE POLICY "calls_insert_member" ON public.call_logs
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = initiator_id AND public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "calls_update_member" ON public.call_logs;
CREATE POLICY "calls_update_member" ON public.call_logs
  FOR UPDATE TO authenticated
  USING (public.is_conversation_member(conversation_id))
  WITH CHECK (public.is_conversation_member(conversation_id));

-- Schema, Table, Sequence & RPC Grants (RLS enforces row-level access)
GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;

GRANT EXECUTE ON FUNCTION public.is_username_available(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.can_register_device(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_vault_salt(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_or_get_dm(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_group_conversation(text, uuid[], text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.bump_conversation_epoch(uuid) TO authenticated;

-- Realtime Publication
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'messages') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'conversations') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'conversation_members') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.conversation_members;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'conversation_key_envelopes') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.conversation_key_envelopes;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'call_logs') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.call_logs;
  END IF;
END $$;

-- Private Storage Bucket for E2EE Media (Images, Files, Voice Notes)
INSERT INTO storage.buckets (id, name, public)
VALUES ('encrypted-media', 'encrypted-media', false)
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "encrypted_media_select" ON storage.objects;
CREATE POLICY "encrypted_media_select" ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'encrypted-media'
    AND split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_conversation_member(split_part(name, '/', 1)::uuid)
  );

DROP POLICY IF EXISTS "encrypted_media_insert" ON storage.objects;
CREATE POLICY "encrypted_media_insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'encrypted-media'
    AND split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_conversation_member(split_part(name, '/', 1)::uuid)
  );

-- Public Avatars Bucket (users can only manage their own folder)
INSERT INTO storage.buckets (id, name, public)
VALUES ('avatars', 'avatars', true)
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "avatars_public_select" ON storage.objects;
CREATE POLICY "avatars_public_select" ON storage.objects
  FOR SELECT TO public
  USING (bucket_id = 'avatars');

DROP POLICY IF EXISTS "avatars_owner_insert" ON storage.objects;
CREATE POLICY "avatars_owner_insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND split_part(name, '/', 1) = auth.uid()::text
  );

DROP POLICY IF EXISTS "avatars_owner_update" ON storage.objects;
CREATE POLICY "avatars_owner_update" ON storage.objects
  FOR UPDATE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND split_part(name, '/', 1) = auth.uid()::text
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND split_part(name, '/', 1) = auth.uid()::text
  );

DROP POLICY IF EXISTS "avatars_owner_delete" ON storage.objects;
CREATE POLICY "avatars_owner_delete" ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND split_part(name, '/', 1) = auth.uid()::text
  );

-- App Releases / In-App Update Control
CREATE TABLE IF NOT EXISTS public.app_releases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  platform text NOT NULL DEFAULT 'all' CHECK (platform IN ('all', 'ios', 'android')),
  latest_version text NOT NULL,
  build_number integer NOT NULL DEFAULT 1,
  is_critical boolean NOT NULL DEFAULT false,
  title text NOT NULL DEFAULT 'Yeni Güncelleme Mevcut',
  message text NOT NULL DEFAULT 'Daha iyi performans ve yeni özellikler için lütfen uygulamayı güncelleyin.',
  download_url text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.app_releases ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "app_releases_select_all" ON public.app_releases;
CREATE POLICY "app_releases_select_all" ON public.app_releases
  FOR SELECT TO anon, authenticated
  USING (true);

GRANT SELECT ON public.app_releases TO anon, authenticated;

-- Reliable WebRTC Call Signaling Table + Atomic Call Join/Leave RPCs
CREATE TABLE IF NOT EXISTS public.call_signals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  call_id uuid NOT NULL REFERENCES public.call_logs(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  sender_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  recipient_id uuid REFERENCES public.profiles(id) ON DELETE CASCADE,
  signal_type text NOT NULL CHECK (
    signal_type IN ('join', 'peer-present', 'offer', 'answer', 'ice', 'media-state', 'leave')
  ),
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_call_signals_call_time
  ON public.call_signals (call_id, created_at ASC);

ALTER TABLE public.call_signals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "call_signals_select_member" ON public.call_signals;
CREATE POLICY "call_signals_select_member" ON public.call_signals
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "call_signals_insert_member" ON public.call_signals;
CREATE POLICY "call_signals_insert_member" ON public.call_signals
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
  );

DROP POLICY IF EXISTS "call_signals_delete_member" ON public.call_signals;
CREATE POLICY "call_signals_delete_member" ON public.call_signals
  FOR DELETE TO authenticated
  USING (public.is_conversation_member(conversation_id));

GRANT SELECT, INSERT, DELETE ON public.call_signals TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'call_signals'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.call_signals;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.join_call(p_call_id uuid)
RETURNS public.call_logs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_row public.call_logs;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO v_row FROM public.call_logs WHERE id = p_call_id;
  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'Call not found';
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  UPDATE public.call_logs
  SET status = CASE WHEN status = 'ringing' THEN 'active' ELSE status END,
      participant_ids = CASE
        WHEN v_me = ANY(participant_ids) THEN participant_ids
        ELSE array_append(participant_ids, v_me)
      END
  WHERE id = p_call_id
  RETURNING * INTO v_row;
  RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.leave_call(
  p_call_id uuid,
  p_final_status text DEFAULT 'ended'
)
RETURNS public.call_logs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_row public.call_logs;
  v_remaining uuid[];
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO v_row FROM public.call_logs WHERE id = p_call_id;
  IF v_row.id IS NULL THEN
    RETURN NULL;
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  v_remaining := array_remove(v_row.participant_ids, v_me);
  IF COALESCE(array_length(v_remaining, 1), 0) = 0
     OR (v_row.status = 'ringing' AND v_row.initiator_id = v_me) THEN
    UPDATE public.call_logs
    SET participant_ids = v_remaining,
        status = p_final_status,
        ended_at = now()
    WHERE id = p_call_id
    RETURNING * INTO v_row;
    DELETE FROM public.call_signals WHERE call_id = p_call_id;
  ELSE
    UPDATE public.call_logs
    SET participant_ids = v_remaining
    WHERE id = p_call_id
    RETURNING * INTO v_row;
  END IF;
  RETURN v_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.join_call(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.leave_call(uuid, text) TO authenticated;
