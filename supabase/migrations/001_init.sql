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
  profanity_filter_enabled boolean NOT NULL DEFAULT false,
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
  last_delivered_at timestamptz NOT NULL DEFAULT now(),
  joined_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (conversation_id, user_id)
);

ALTER TABLE public.conversation_members REPLICA IDENTITY FULL;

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

CREATE OR REPLACE FUNCTION public.get_my_vault_salt()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT vault_salt
  FROM public.profiles
  WHERE id = auth.uid()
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
  v_clean_title text := trim(COALESCE(p_title, ''));
  v_clean_desc text := trim(COALESCE(p_description, ''));
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF char_length(v_clean_title) < 1 OR char_length(v_clean_title) > 80 THEN
    RAISE EXCEPTION 'Group title must be between 1 and 80 characters';
  END IF;
  IF char_length(v_clean_desc) > 300 THEN
    RAISE EXCEPTION 'Group description cannot exceed 300 characters';
  END IF;
  IF COALESCE(array_length(p_member_ids, 1), 0) > 100 THEN
    RAISE EXCEPTION 'Too many initial group members';
  END IF;

  INSERT INTO public.conversations (is_group, title, description, avatar_color, created_by)
  VALUES (true, v_clean_title, v_clean_desc, COALESCE(p_avatar_color, '#007AFF'), v_me)
  RETURNING id INTO v_conv_id;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (v_conv_id, v_me, 'admin')
  ON CONFLICT DO NOTHING;

  IF p_member_ids IS NOT NULL THEN
    FOREACH v_uid IN ARRAY p_member_ids LOOP
      IF v_uid IS NOT NULL AND v_uid <> v_me
         AND EXISTS (SELECT 1 FROM public.profiles WHERE id = v_uid) THEN
        INSERT INTO public.conversation_members (conversation_id, user_id, role)
        VALUES (v_conv_id, v_uid, 'member')
        ON CONFLICT DO NOTHING;
      END IF;
    END LOOP;
  END IF;

  RETURN v_conv_id;
END;
$$;

-- Atomic epoch rotation when group membership changes (admins only)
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
  IF v_me IS NULL OR NOT public.is_conversation_admin(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Only admins can rotate conversation epoch';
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
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = id
    AND char_length(trim(COALESCE(device_id, ''))) >= 8
  );

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
  FOR UPDATE TO authenticated USING (auth.uid() = id) WITH CHECK (auth.uid() = id);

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
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Immutable profile fields cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_profile_immutable_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_immutable_fields
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_profile_immutable_fields();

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
  WITH CHECK (
    public.is_conversation_admin(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.conversations c
      WHERE c.id = conversation_id
        AND c.is_group = true
    )
  );

DROP POLICY IF EXISTS "members_update_self_or_admin" ON public.conversation_members;
CREATE POLICY "members_update_self_or_admin" ON public.conversation_members
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id OR public.is_conversation_admin(conversation_id))
  WITH CHECK (auth.uid() = user_id OR public.is_conversation_admin(conversation_id));

CREATE OR REPLACE FUNCTION public.protect_conversation_member_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_is_group boolean;
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.joined_at IS DISTINCT FROM OLD.joined_at THEN
      RAISE EXCEPTION 'Membership identity fields cannot be modified';
    END IF;

    IF NEW.role IS DISTINCT FROM OLD.role THEN
      SELECT is_group INTO v_is_group
      FROM public.conversations
      WHERE id = OLD.conversation_id;

      IF NOT COALESCE(v_is_group, false)
         OR NOT public.is_conversation_admin(OLD.conversation_id, auth.uid()) THEN
        RAISE EXCEPTION 'Only group admins can change member roles';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_conversation_member_fields ON public.conversation_members;
CREATE TRIGGER trg_protect_conversation_member_fields
  BEFORE UPDATE ON public.conversation_members
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_conversation_member_fields();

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
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND public.is_conversation_member(conversation_id, recipient_id)
    AND (
      public.is_conversation_admin(conversation_id)
      OR epoch = 1
    )
  );

DROP POLICY IF EXISTS "envelopes_update_member" ON public.conversation_key_envelopes;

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

CREATE OR REPLACE FUNCTION public.protect_message_immutable_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.sender_id IS DISTINCT FROM OLD.sender_id
       OR NEW.epoch IS DISTINCT FROM OLD.epoch
       OR NEW.message_type IS DISTINCT FROM OLD.message_type
       OR NEW.reply_to_id IS DISTINCT FROM OLD.reply_to_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Immutable message metadata cannot be modified';
    END IF;
    IF OLD.is_deleted THEN
      RAISE EXCEPTION 'Deleted messages cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_message_immutable_fields ON public.messages;
CREATE TRIGGER trg_protect_message_immutable_fields
  BEFORE UPDATE ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_message_immutable_fields();

-- Call logs policies
DROP POLICY IF EXISTS "calls_select_member" ON public.call_logs;
CREATE POLICY "calls_select_member" ON public.call_logs
  FOR SELECT TO authenticated USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "calls_insert_member" ON public.call_logs;
CREATE POLICY "calls_insert_member" ON public.call_logs
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = initiator_id
    AND public.is_conversation_member(conversation_id)
    AND status = 'ringing'
    AND participant_ids = ARRAY[auth.uid()]
  );

DROP POLICY IF EXISTS "calls_update_member" ON public.call_logs;

-- Schema, Table, Sequence & RPC Grants (RLS enforces row-level access)
GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;

REVOKE SELECT, UPDATE, DELETE ON public.profiles FROM authenticated;
GRANT SELECT (
  id,
  username,
  display_name,
  bio,
  avatar_color,
  avatar_url,
  identity_dh_pub,
  identity_sign_pub,
  last_seen_at,
  created_at
) ON public.profiles TO authenticated;
GRANT UPDATE (
  display_name,
  bio,
  avatar_color,
  avatar_url,
  vault_salt,
  last_seen_at
) ON public.profiles TO authenticated;
REVOKE UPDATE, DELETE ON public.conversation_key_envelopes FROM authenticated;
REVOKE UPDATE, DELETE ON public.call_logs FROM authenticated;

GRANT EXECUTE ON FUNCTION public.is_username_available(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.can_register_device(text) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.get_my_vault_salt() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_vault_salt() TO authenticated;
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
    AND EXISTS (
      SELECT 1
      FROM public.call_logs cl
      WHERE cl.id = call_id
        AND cl.conversation_id = call_signals.conversation_id
        AND cl.status IN ('ringing', 'active')
    )
  );

DROP POLICY IF EXISTS "call_signals_delete_member" ON public.call_signals;
CREATE POLICY "call_signals_delete_member" ON public.call_signals
  FOR DELETE TO authenticated
  USING (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
  );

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
  IF public.is_user_restricted_in_conversation(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Restricted users cannot join calls';
  END IF;
  IF v_row.status IN ('ended', 'missed', 'declined') THEN
    RAISE EXCEPTION 'Call has already ended';
  END IF;
  IF NOT (v_me = ANY(v_row.participant_ids))
     AND COALESCE(array_length(v_row.participant_ids, 1), 0) >= 10 THEN
    RAISE EXCEPTION 'Call participant limit reached';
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
  v_safe_status text;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  v_safe_status := CASE
    WHEN p_final_status IN ('ended', 'missed', 'declined') THEN p_final_status
    ELSE 'ended'
  END;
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
        status = v_safe_status,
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

CREATE OR REPLACE FUNCTION public.decline_call(p_call_id uuid)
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
    RETURN NULL;
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF v_row.status = 'ringing' AND COALESCE(array_length(v_row.participant_ids, 1), 0) <= 1 THEN
    UPDATE public.call_logs
    SET status = 'declined',
        ended_at = now()
    WHERE id = p_call_id
    RETURNING * INTO v_row;
    DELETE FROM public.call_signals WHERE call_id = p_call_id;
  END IF;
  RETURN v_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.join_call(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.leave_call(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decline_call(uuid) TO authenticated;

-- Group Admin Profanity Filter + Escalating Mute/Ban Moderation
CREATE TABLE IF NOT EXISTS public.group_moderation_states (
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  violation_count integer NOT NULL DEFAULT 0,
  muted_until timestamptz,
  banned_until timestamptz,
  last_violation_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (conversation_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_moderation_conv_user
  ON public.group_moderation_states (conversation_id, user_id);

ALTER TABLE public.group_moderation_states ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "moderation_select_member" ON public.group_moderation_states;
CREATE POLICY "moderation_select_member" ON public.group_moderation_states
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversation_id));

GRANT SELECT ON public.group_moderation_states TO authenticated;

CREATE OR REPLACE FUNCTION public.is_user_restricted_in_conversation(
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
    FROM public.group_moderation_states gms
    WHERE gms.conversation_id = p_conv_id
      AND gms.user_id = p_user_id
      AND (
        (gms.muted_until IS NOT NULL AND gms.muted_until > now())
        OR (gms.banned_until IS NOT NULL AND gms.banned_until > now())
      )
  );
$$;

DROP POLICY IF EXISTS "messages_insert_member" ON public.messages;
CREATE POLICY "messages_insert_member" ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

DROP POLICY IF EXISTS "messages_update_sender" ON public.messages;
CREATE POLICY "messages_update_sender" ON public.messages
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  )
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

DROP POLICY IF EXISTS "envelopes_insert_member" ON public.conversation_key_envelopes;
CREATE POLICY "envelopes_insert_member" ON public.conversation_key_envelopes
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND public.is_conversation_member(conversation_id, recipient_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND (
      public.is_conversation_admin(conversation_id)
      OR epoch = 1
    )
  );

DROP POLICY IF EXISTS "calls_insert_member" ON public.call_logs;
CREATE POLICY "calls_insert_member" ON public.call_logs
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = initiator_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND status = 'ringing'
    AND participant_ids = ARRAY[auth.uid()]
  );

DROP POLICY IF EXISTS "call_signals_insert_member" ON public.call_signals;
CREATE POLICY "call_signals_insert_member" ON public.call_signals
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.call_logs cl
      WHERE cl.id = call_id
        AND cl.conversation_id = call_signals.conversation_id
        AND cl.status IN ('ringing', 'active')
    )
  );

DROP POLICY IF EXISTS "encrypted_media_insert" ON storage.objects;
CREATE POLICY "encrypted_media_insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'encrypted-media'
    AND split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_conversation_member(split_part(name, '/', 1)::uuid)
    AND NOT public.is_user_restricted_in_conversation(split_part(name, '/', 1)::uuid)
  );

CREATE OR REPLACE FUNCTION public.set_group_profanity_filter(
  p_conv_id uuid,
  p_enabled boolean
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_admin(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Only group admins can change profanity filter settings';
  END IF;

  UPDATE public.conversations
  SET profanity_filter_enabled = p_enabled,
      updated_at = now()
  WHERE id = p_conv_id AND is_group = true;

  RETURN p_enabled;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_profanity_violation(p_conv_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_filter_on boolean;
  v_is_group boolean;
  v_is_admin boolean;
  v_count integer;
  v_muted_until timestamptz := NULL;
  v_banned_until timestamptz := NULL;
  v_action text := 'warn';
  v_duration_minutes integer := 0;
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_member(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT is_group, profanity_filter_enabled
  INTO v_is_group, v_filter_on
  FROM public.conversations
  WHERE id = p_conv_id;

  IF NOT COALESCE(v_is_group, false) OR NOT COALESCE(v_filter_on, false) THEN
    RETURN jsonb_build_object(
      'violation_count', 0,
      'action', 'none',
      'duration_minutes', 0
    );
  END IF;

  v_is_admin := public.is_conversation_admin(p_conv_id, v_me);
  IF v_is_admin THEN
    RETURN jsonb_build_object(
      'violation_count', 0,
      'action', 'admin_filtered',
      'duration_minutes', 0
    );
  END IF;

  INSERT INTO public.group_moderation_states (conversation_id, user_id, violation_count, last_violation_at, updated_at)
  VALUES (p_conv_id, v_me, 1, now(), now())
  ON CONFLICT (conversation_id, user_id)
  DO UPDATE SET
    violation_count = public.group_moderation_states.violation_count + 1,
    last_violation_at = now(),
    updated_at = now()
  RETURNING violation_count INTO v_count;

  IF v_count = 1 THEN
    v_action := 'warn';
    v_duration_minutes := 0;
  ELSIF v_count = 2 THEN
    v_action := 'mute';
    v_duration_minutes := 60;
    v_muted_until := now() + interval '1 hour';
  ELSIF v_count = 3 THEN
    v_action := 'mute';
    v_duration_minutes := 180;
    v_muted_until := now() + interval '3 hours';
  ELSIF v_count = 4 THEN
    v_action := 'ban';
    v_duration_minutes := 60;
    v_banned_until := now() + interval '1 hour';
  ELSIF v_count = 5 THEN
    v_action := 'ban';
    v_duration_minutes := 360;
    v_banned_until := now() + interval '6 hours';
  ELSIF v_count = 6 THEN
    v_action := 'ban';
    v_duration_minutes := 1440;
    v_banned_until := now() + interval '24 hours';
  ELSE
    v_action := 'ban';
    v_duration_minutes := 4320;
    v_banned_until := now() + interval '72 hours';
  END IF;

  UPDATE public.group_moderation_states
  SET muted_until = COALESCE(v_muted_until, muted_until),
      banned_until = COALESCE(v_banned_until, banned_until),
      updated_at = now()
  WHERE conversation_id = p_conv_id AND user_id = v_me;

  RETURN jsonb_build_object(
    'violation_count', v_count,
    'action', v_action,
    'duration_minutes', v_duration_minutes,
    'muted_until', v_muted_until,
    'banned_until', v_banned_until
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.clear_member_moderation(
  p_conv_id uuid,
  p_target_user_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL OR NOT public.is_conversation_admin(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Only group admins can lift restrictions';
  END IF;

  UPDATE public.group_moderation_states
  SET violation_count = 0,
      muted_until = NULL,
      banned_until = NULL,
      updated_at = now()
  WHERE conversation_id = p_conv_id AND user_id = p_target_user_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.set_group_profanity_filter(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_profanity_violation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.clear_member_moderation(uuid, uuid) TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'group_moderation_states'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.group_moderation_states;
  END IF;
END $$;

-- E2EE Message Emoji Reactions
CREATE TABLE IF NOT EXISTS public.message_reactions (
  message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  epoch integer NOT NULL DEFAULT 1,
  ciphertext text NOT NULL,
  nonce text NOT NULL,
  msg_salt text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_message_reactions_conv
  ON public.message_reactions (conversation_id, message_id);

ALTER TABLE public.message_reactions REPLICA IDENTITY FULL;
ALTER TABLE public.message_reactions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "reactions_select_member" ON public.message_reactions;
CREATE POLICY "reactions_select_member" ON public.message_reactions
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "reactions_insert_member" ON public.message_reactions;
CREATE POLICY "reactions_insert_member" ON public.message_reactions
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.messages m
      WHERE m.id = message_id
        AND m.conversation_id = message_reactions.conversation_id
        AND NOT m.is_deleted
        AND m.message_type NOT IN ('system', 'call')
    )
  );

DROP POLICY IF EXISTS "reactions_update_own" ON public.message_reactions;
CREATE POLICY "reactions_update_own" ON public.message_reactions
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  )
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

DROP POLICY IF EXISTS "reactions_delete_own" ON public.message_reactions;
CREATE POLICY "reactions_delete_own" ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

CREATE OR REPLACE FUNCTION public.protect_reaction_immutable_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.message_id IS DISTINCT FROM OLD.message_id
       OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
      RAISE EXCEPTION 'Reaction identity fields cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_reaction_immutable_fields ON public.message_reactions;
CREATE TRIGGER trg_protect_reaction_immutable_fields
  BEFORE UPDATE ON public.message_reactions
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_reaction_immutable_fields();

GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_reactions TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'message_reactions'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.message_reactions;
  END IF;
END $$;

-- Delivery & Read Receipts (Server-Timestamped RPCs)
CREATE OR REPLACE FUNCTION public.mark_conversation_read(p_conv_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RETURN;
  END IF;

  UPDATE public.conversation_members
  SET last_read_at = GREATEST(last_read_at, now()),
      last_delivered_at = GREATEST(COALESCE(last_delivered_at, now()), now())
  WHERE conversation_id = p_conv_id
    AND user_id = v_me;
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_conversations_delivered(p_conv_ids uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL OR p_conv_ids IS NULL OR COALESCE(array_length(p_conv_ids, 1), 0) = 0 THEN
    RETURN;
  END IF;

  UPDATE public.conversation_members
  SET last_delivered_at = GREATEST(COALESCE(last_delivered_at, now()), now())
  WHERE user_id = v_me
    AND conversation_id = ANY(p_conv_ids);
END;
$$;

REVOKE ALL ON FUNCTION public.mark_conversation_read(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.mark_conversations_delivered(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mark_conversation_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_conversations_delivered(uuid[]) TO authenticated;

-- =============================================================================
-- User Blocking (Migration 009)
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.user_blocks (
  blocker_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  blocked_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);

CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked
  ON public.user_blocks (blocked_id, blocker_id);

ALTER TABLE public.user_blocks REPLICA IDENTITY FULL;
ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "user_blocks_select_participant" ON public.user_blocks;
CREATE POLICY "user_blocks_select_participant" ON public.user_blocks
  FOR SELECT TO authenticated
  USING (auth.uid() = blocker_id OR auth.uid() = blocked_id);

DROP POLICY IF EXISTS "user_blocks_insert_own" ON public.user_blocks;
CREATE POLICY "user_blocks_insert_own" ON public.user_blocks
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = blocker_id AND blocker_id <> blocked_id);

DROP POLICY IF EXISTS "user_blocks_delete_own" ON public.user_blocks;
CREATE POLICY "user_blocks_delete_own" ON public.user_blocks
  FOR DELETE TO authenticated
  USING (auth.uid() = blocker_id);

GRANT SELECT, INSERT, DELETE ON public.user_blocks TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'user_blocks'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.user_blocks;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.is_dm_blocked(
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
    FROM public.conversations c
    JOIN public.conversation_members cm
      ON cm.conversation_id = c.id AND cm.user_id <> p_user_id
    JOIN public.user_blocks ub
      ON (ub.blocker_id = p_user_id AND ub.blocked_id = cm.user_id)
      OR (ub.blocker_id = cm.user_id AND ub.blocked_id = p_user_id)
    WHERE c.id = p_conv_id
      AND c.is_group = false
  );
$$;

DROP POLICY IF EXISTS "messages_insert_member" ON public.messages;
CREATE POLICY "messages_insert_member" ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

DROP POLICY IF EXISTS "messages_update_sender" ON public.messages;
CREATE POLICY "messages_update_sender" ON public.messages
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  )
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

DROP POLICY IF EXISTS "reactions_insert_member" ON public.message_reactions;
CREATE POLICY "reactions_insert_member" ON public.message_reactions
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.messages m
      WHERE m.id = message_id
        AND m.conversation_id = message_reactions.conversation_id
        AND NOT m.is_deleted
        AND m.message_type NOT IN ('system', 'call')
    )
  );

DROP POLICY IF EXISTS "reactions_update_own" ON public.message_reactions;
CREATE POLICY "reactions_update_own" ON public.message_reactions
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  )
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

DROP POLICY IF EXISTS "reactions_delete_own" ON public.message_reactions;
CREATE POLICY "reactions_delete_own" ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
  );

DROP POLICY IF EXISTS "calls_insert_member" ON public.call_logs;
CREATE POLICY "calls_insert_member" ON public.call_logs
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = initiator_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
    AND status = 'ringing'
    AND participant_ids = ARRAY[auth.uid()]
  );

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
  IF public.is_user_restricted_in_conversation(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Restricted users cannot join calls';
  END IF;
  IF public.is_dm_blocked(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Call blocked between users';
  END IF;
  IF v_row.status IN ('ended', 'missed', 'declined') THEN
    RAISE EXCEPTION 'Call has already ended';
  END IF;
  IF NOT (v_me = ANY(v_row.participant_ids))
     AND COALESCE(array_length(v_row.participant_ids, 1), 0) >= 10 THEN
    RAISE EXCEPTION 'Call participant limit reached';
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

DROP POLICY IF EXISTS "call_signals_insert_member" ON public.call_signals;
CREATE POLICY "call_signals_insert_member" ON public.call_signals
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND NOT public.is_dm_blocked(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.call_logs cl
      WHERE cl.id = call_id
        AND cl.conversation_id = call_signals.conversation_id
        AND cl.status IN ('ringing', 'active')
    )
  );

DROP POLICY IF EXISTS "encrypted_media_insert" ON storage.objects;
CREATE POLICY "encrypted_media_insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'encrypted-media'
    AND split_part(name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_conversation_member(split_part(name, '/', 1)::uuid)
    AND NOT public.is_user_restricted_in_conversation(split_part(name, '/', 1)::uuid)
    AND NOT public.is_dm_blocked(split_part(name, '/', 1)::uuid)
  );

-- =============================================================================
-- User Registration Member Numbers (Migration 010)
-- =============================================================================

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS member_number integer;

CREATE SEQUENCE IF NOT EXISTS public.profiles_member_number_seq
  AS integer
  START WITH 1
  INCREMENT BY 1
  OWNED BY public.profiles.member_number;

WITH ranked AS (
  SELECT
    id,
    COALESCE((SELECT MAX(member_number) FROM public.profiles), 0)
      + ROW_NUMBER() OVER (ORDER BY created_at ASC, id ASC) AS assigned_num
  FROM public.profiles
  WHERE member_number IS NULL
)
UPDATE public.profiles p
SET member_number = r.assigned_num
FROM ranked r
WHERE p.id = r.id;

SELECT setval(
  'public.profiles_member_number_seq',
  COALESCE((SELECT MAX(member_number) FROM public.profiles), 0) + 1,
  false
);

ALTER TABLE public.profiles
  ALTER COLUMN member_number SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_profiles_member_number_unique
  ON public.profiles (member_number);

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
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_assign_profile_member_number ON public.profiles;
CREATE TRIGGER trg_assign_profile_member_number
  BEFORE INSERT ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.assign_profile_member_number();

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
       OR NEW.member_number IS DISTINCT FROM OLD.member_number THEN
      RAISE EXCEPTION 'Immutable profile fields cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

GRANT SELECT (member_number) ON public.profiles TO authenticated;

-- =============================================================================
-- Android Push Notification Tokens (Migration 011)
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.user_push_tokens (
  token text PRIMARY KEY CHECK (char_length(token) BETWEEN 20 AND 512),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  platform text NOT NULL DEFAULT 'android' CHECK (platform IN ('android')),
  device_id text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_user_push_tokens_user_id
  ON public.user_push_tokens (user_id, platform);

ALTER TABLE public.user_push_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.user_push_tokens FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.register_push_token(
  p_token text,
  p_platform text DEFAULT 'android',
  p_device_id text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_clean text := trim(COALESCE(p_token, ''));
  v_platform text := lower(trim(COALESCE(p_platform, 'android')));
  v_device text := NULLIF(trim(COALESCE(p_device_id, '')), '');
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF v_platform <> 'android' THEN
    RAISE EXCEPTION 'Unsupported push platform';
  END IF;
  IF char_length(v_clean) < 20 OR char_length(v_clean) > 512 THEN
    RAISE EXCEPTION 'Invalid push token length';
  END IF;

  INSERT INTO public.user_push_tokens (token, user_id, platform, device_id, updated_at)
  VALUES (v_clean, v_me, v_platform, v_device, now())
  ON CONFLICT (token) DO UPDATE
    SET user_id = v_me,
        platform = EXCLUDED.platform,
        device_id = EXCLUDED.device_id,
        updated_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.unregister_push_token(p_token text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_clean text := trim(COALESCE(p_token, ''));
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF v_clean = '' THEN
    RETURN;
  END IF;

  DELETE FROM public.user_push_tokens
  WHERE token = v_clean
    AND user_id = v_me;
END;
$$;

REVOKE ALL ON FUNCTION public.register_push_token(text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.unregister_push_token(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_push_token(text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_push_token(text) TO authenticated;

-- =============================================================================
-- Moderator Roles, Support Tickets & Web Account Invites (Migration 012)
-- =============================================================================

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
SET search_path = public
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
SET search_path = public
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
SET search_path = public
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
SET search_path = public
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
SET search_path = public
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
SET search_path = public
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
