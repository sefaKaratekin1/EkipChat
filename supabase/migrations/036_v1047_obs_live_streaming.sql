-- Migration 036: v1.0.47 OBS Studio RTMP/WHEP Live Streaming
-- Supports self-hosted MediaMTX + Caddy on Oracle Cloud VPS (dbflsmp.duckdns.org:8443 / :1935)

-- 1. Extend live_streams with source_type and playback URLs
ALTER TABLE public.live_streams
  ADD COLUMN IF NOT EXISTS source_type text NOT NULL DEFAULT 'webrtc'
    CHECK (source_type IN ('webrtc', 'obs')),
  ADD COLUMN IF NOT EXISTS playback_url text,
  ADD COLUMN IF NOT EXISTS hls_url text;

-- 2. Per-user OBS stream keys (hashed with SHA-256; plaintext only shown once on rotation)
CREATE TABLE IF NOT EXISTS public.live_stream_keys (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  stream_slug text NOT NULL UNIQUE,
  key_hash text NOT NULL UNIQUE,
  key_prefix text NOT NULL DEFAULT '',
  default_title text NOT NULL DEFAULT '' CHECK (char_length(default_title) <= 120),
  default_visibility text NOT NULL DEFAULT 'followers' CHECK (default_visibility IN ('public', 'followers')),
  default_school_scope text NOT NULL DEFAULT 'all' CHECK (default_school_scope IN ('all', 'school')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.live_stream_keys ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "live_stream_keys_select_own" ON public.live_stream_keys;
CREATE POLICY "live_stream_keys_select_own"
  ON public.live_stream_keys
  FOR SELECT
  TO authenticated
  USING ((select auth.uid()) = user_id);

-- 3. Server-to-server webhook secret (MediaMTX -> obs-stream-hook)
CREATE TABLE IF NOT EXISTS public.obs_server_secrets (
  id text PRIMARY KEY,
  webhook_secret text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.obs_server_secrets ENABLE ROW LEVEL SECURITY;

-- Explicit grants (this project revokes default public grants)
GRANT SELECT ON public.live_stream_keys TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.live_stream_keys TO service_role;
GRANT SELECT, INSERT, UPDATE ON public.live_streams TO service_role;
GRANT SELECT ON public.obs_server_secrets TO service_role;
GRANT SELECT ON public.profiles TO service_role;
GRANT INSERT ON public.user_notifications TO service_role;
GRANT SELECT ON public.user_follows, public.close_friends, public.user_blocks TO service_role;

GRANT EXECUTE ON FUNCTION public.can_view_live_stream(uuid, text, text, text, uuid) TO service_role;

-- Seed default webhook secret once
INSERT INTO public.obs_server_secrets (id, webhook_secret)
VALUES ('default', encode(extensions.gen_random_bytes(32), 'hex'))
ON CONFLICT (id) DO NOTHING;

-- 4. RPC: fetch current user's OBS stream configuration (never returns plaintext key)
CREATE OR REPLACE FUNCTION public.get_my_obs_stream_config()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_row public.live_stream_keys%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  SELECT *
    INTO v_row
  FROM public.live_stream_keys
  WHERE user_id = v_uid;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'has_key', false,
      'stream_slug', NULL,
      'key_prefix', '',
      'default_title', '',
      'default_visibility', 'followers',
      'default_school_scope', 'all',
      'rtmp_server', 'rtmp://dbflsmp.duckdns.org:1935/live',
      'whep_base', 'https://dbflsmp.duckdns.org:8443/live',
      'updated_at', NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'has_key', true,
    'stream_slug', v_row.stream_slug,
    'key_prefix', v_row.key_prefix,
    'default_title', v_row.default_title,
    'default_visibility', v_row.default_visibility,
    'default_school_scope', v_row.default_school_scope,
    'rtmp_server', 'rtmp://dbflsmp.duckdns.org:1935/live',
    'whep_base', 'https://dbflsmp.duckdns.org:8443/live',
    'updated_at', v_row.updated_at
  );
END;
$$;

-- 5. RPC: generate or rotate the user's OBS stream key (plaintext returned once)
CREATE OR REPLACE FUNCTION public.rotate_my_obs_stream_key(
  p_title text DEFAULT NULL,
  p_visibility text DEFAULT NULL,
  p_school_scope text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_username text;
  v_slug text;
  v_raw_key text;
  v_key_hash text;
  v_key_prefix text;
  v_title text;
  v_visibility text;
  v_school_scope text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  SELECT username
    INTO v_username
  FROM public.profiles
  WHERE id = v_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Profil bulunamadı.';
  END IF;

  v_slug := lower(regexp_replace(COALESCE(v_username, ''), '[^a-z0-9_.]', '', 'g'));
  IF char_length(v_slug) < 3 OR char_length(v_slug) > 24 THEN
    v_slug := 'u_' || substr(replace(v_uid::text, '-', ''), 1, 10);
  END IF;

  -- Ensure slug doesn't collide with another user
  IF EXISTS (
    SELECT 1 FROM public.live_stream_keys
    WHERE stream_slug = v_slug AND user_id <> v_uid
  ) THEN
    v_slug := left(v_slug, 15) || '_' || substr(replace(v_uid::text, '-', ''), 1, 6);
  END IF;

  v_title := left(trim(COALESCE(p_title, '')), 120);
  v_visibility := CASE
    WHEN lower(trim(COALESCE(p_visibility, ''))) IN ('public', 'followers')
      THEN lower(trim(p_visibility))
    ELSE 'followers'
  END;
  v_school_scope := CASE
    WHEN lower(trim(COALESCE(p_school_scope, ''))) IN ('all', 'school')
      THEN lower(trim(p_school_scope))
    ELSE 'all'
  END;

  v_raw_key := 'ekip_sk_' || encode(gen_random_bytes(20), 'hex');
  v_key_hash := encode(digest(v_raw_key, 'sha256'), 'hex');
  v_key_prefix := left(v_raw_key, 12);

  INSERT INTO public.live_stream_keys (
    user_id,
    stream_slug,
    key_hash,
    key_prefix,
    default_title,
    default_visibility,
    default_school_scope,
    created_at,
    updated_at
  )
  VALUES (
    v_uid,
    v_slug,
    v_key_hash,
    v_key_prefix,
    v_title,
    v_visibility,
    v_school_scope,
    now(),
    now()
  )
  ON CONFLICT (user_id) DO UPDATE
  SET stream_slug = EXCLUDED.stream_slug,
      key_hash = EXCLUDED.key_hash,
      key_prefix = EXCLUDED.key_prefix,
      default_title = CASE
        WHEN p_title IS NULL THEN public.live_stream_keys.default_title
        ELSE EXCLUDED.default_title
      END,
      default_visibility = CASE
        WHEN p_visibility IS NULL THEN public.live_stream_keys.default_visibility
        ELSE EXCLUDED.default_visibility
      END,
      default_school_scope = CASE
        WHEN p_school_scope IS NULL THEN public.live_stream_keys.default_school_scope
        ELSE EXCLUDED.default_school_scope
      END,
      updated_at = now()
  RETURNING stream_slug, default_title, default_visibility, default_school_scope
    INTO v_slug, v_title, v_visibility, v_school_scope;

  RETURN jsonb_build_object(
    'has_key', true,
    'stream_slug', v_slug,
    'stream_key', v_raw_key,
    'obs_stream_key', v_slug || '?key=' || v_raw_key,
    'key_prefix', v_key_prefix,
    'rtmp_server', 'rtmp://dbflsmp.duckdns.org:1935/live',
    'whep_base', 'https://dbflsmp.duckdns.org:8443/live',
    'default_title', v_title,
    'default_visibility', v_visibility,
    'default_school_scope', v_school_scope
  );
END;
$$;

-- 6. RPC: update default OBS title/visibility/scope (and active OBS live stream if running)
CREATE OR REPLACE FUNCTION public.update_my_obs_stream_settings(
  p_title text,
  p_visibility text,
  p_school_scope text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_title text := left(trim(COALESCE(p_title, '')), 120);
  v_visibility text;
  v_school_scope text;
  v_row public.live_stream_keys%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  v_visibility := CASE
    WHEN lower(trim(COALESCE(p_visibility, ''))) IN ('public', 'followers')
      THEN lower(trim(p_visibility))
    ELSE 'followers'
  END;
  v_school_scope := CASE
    WHEN lower(trim(COALESCE(p_school_scope, ''))) IN ('all', 'school')
      THEN lower(trim(p_school_scope))
    ELSE 'all'
  END;

  UPDATE public.live_stream_keys
  SET default_title = v_title,
      default_visibility = v_visibility,
      default_school_scope = v_school_scope,
      updated_at = now()
  WHERE user_id = v_uid
  RETURNING * INTO v_row;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Önce bir OBS yayın anahtarı oluşturmalısınız.';
  END IF;

  UPDATE public.live_streams
  SET title = v_title,
      visibility = v_visibility,
      school_scope = v_school_scope
  WHERE host_id = v_uid
    AND status = 'live'
    AND source_type = 'obs';

  RETURN jsonb_build_object(
    'has_key', true,
    'stream_slug', v_row.stream_slug,
    'key_prefix', v_row.key_prefix,
    'default_title', v_row.default_title,
    'default_visibility', v_row.default_visibility,
    'default_school_scope', v_row.default_school_scope,
    'rtmp_server', 'rtmp://dbflsmp.duckdns.org:1935/live',
    'whep_base', 'https://dbflsmp.duckdns.org:8443/live',
    'updated_at', v_row.updated_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_obs_stream_config() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_obs_stream_config() TO authenticated;

REVOKE ALL ON FUNCTION public.rotate_my_obs_stream_key(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.rotate_my_obs_stream_key(text, text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.update_my_obs_stream_settings(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_my_obs_stream_settings(text, text, text) TO authenticated;
