-- Migration 035: eAuth OAuth 2.0 + PKCE Ecosystem SSO
-- Enables "Sign in with Ekip" for side projects (e.g. EkipRoyale) without ever exposing E2EE private keys.

CREATE TABLE IF NOT EXISTS public.oauth_clients (
  client_id text PRIMARY KEY,
  name text NOT NULL,
  description text NOT NULL DEFAULT '',
  logo_url text,
  accent_color text NOT NULL DEFAULT '#111111',
  redirect_uris text[] NOT NULL,
  allowed_scopes text[] NOT NULL DEFAULT ARRAY['profile']::text[],
  is_first_party boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  owner_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.oauth_authorization_codes (
  code_hash text PRIMARY KEY,
  client_id text NOT NULL REFERENCES public.oauth_clients(client_id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  redirect_uri text NOT NULL,
  scope text NOT NULL DEFAULT 'profile',
  code_challenge text NOT NULL,
  code_challenge_method text NOT NULL DEFAULT 'S256' CHECK (code_challenge_method = 'S256'),
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.oauth_user_grants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  client_id text NOT NULL REFERENCES public.oauth_clients(client_id) ON DELETE CASCADE,
  scope text NOT NULL DEFAULT 'profile',
  granted_at timestamptz NOT NULL DEFAULT now(),
  last_used_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz,
  UNIQUE (user_id, client_id)
);

CREATE TABLE IF NOT EXISTS public.oauth_access_tokens (
  token_hash text PRIMARY KEY,
  client_id text NOT NULL REFERENCES public.oauth_clients(client_id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  scope text NOT NULL DEFAULT 'profile',
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Indexes
CREATE INDEX IF NOT EXISTS idx_oauth_codes_expires_at
  ON public.oauth_authorization_codes(expires_at);

CREATE INDEX IF NOT EXISTS idx_oauth_grants_user_active
  ON public.oauth_user_grants(user_id)
  WHERE revoked_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_oauth_tokens_user_client_active
  ON public.oauth_access_tokens(user_id, client_id)
  WHERE revoked_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_oauth_tokens_expires_at
  ON public.oauth_access_tokens(expires_at);

-- Enable RLS on all 4 tables
ALTER TABLE public.oauth_clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.oauth_authorization_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.oauth_user_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.oauth_access_tokens ENABLE ROW LEVEL SECURITY;

-- Policies for oauth_clients
DROP POLICY IF EXISTS "oauth_clients_select_active" ON public.oauth_clients;
CREATE POLICY "oauth_clients_select_active"
  ON public.oauth_clients
  FOR SELECT
  TO anon, authenticated
  USING (is_active = true);

DROP POLICY IF EXISTS "oauth_clients_mod_all" ON public.oauth_clients;
CREATE POLICY "oauth_clients_mod_all"
  ON public.oauth_clients
  FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND is_moderator = true
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND is_moderator = true
    )
  );

-- Policies for oauth_user_grants
DROP POLICY IF EXISTS "oauth_user_grants_select_own" ON public.oauth_user_grants;
CREATE POLICY "oauth_user_grants_select_own"
  ON public.oauth_user_grants
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

-- Explicit table grants (oauth_authorization_codes and oauth_access_tokens are service-role only)
GRANT SELECT ON public.oauth_clients TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.oauth_clients TO authenticated;
GRANT SELECT ON public.oauth_user_grants TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.oauth_clients TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.oauth_authorization_codes TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.oauth_user_grants TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.oauth_access_tokens TO service_role;
GRANT SELECT ON public.profiles TO service_role;

-- SECURITY DEFINER RPC: list current user's active connected apps
CREATE OR REPLACE FUNCTION public.get_my_connected_oauth_apps()
RETURNS TABLE (
  client_id text,
  name text,
  description text,
  logo_url text,
  accent_color text,
  is_first_party boolean,
  scope text,
  granted_at timestamptz,
  last_used_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT
    c.client_id,
    c.name,
    c.description,
    c.logo_url,
    c.accent_color,
    c.is_first_party,
    g.scope,
    g.granted_at,
    g.last_used_at
  FROM public.oauth_user_grants g
  JOIN public.oauth_clients c ON c.client_id = g.client_id
  WHERE g.user_id = auth.uid()
    AND g.revoked_at IS NULL
  ORDER BY g.last_used_at DESC;
$$;

-- SECURITY DEFINER RPC: revoke grant and all active access tokens for a client
CREATE OR REPLACE FUNCTION public.revoke_oauth_grant(p_client_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_updated int := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF p_client_id IS NULL OR length(trim(p_client_id)) = 0 THEN
    RETURN false;
  END IF;

  UPDATE public.oauth_user_grants
  SET revoked_at = v_now
  WHERE user_id = v_uid
    AND client_id = p_client_id
    AND revoked_at IS NULL;

  GET DIAGNOSTICS v_updated = ROW_COUNT;

  UPDATE public.oauth_access_tokens
  SET revoked_at = v_now
  WHERE user_id = v_uid
    AND client_id = p_client_id
    AND revoked_at IS NULL;

  RETURN v_updated > 0;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_connected_oauth_apps() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_connected_oauth_apps() TO authenticated;

REVOKE ALL ON FUNCTION public.revoke_oauth_grant(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.revoke_oauth_grant(text) TO authenticated;

-- Seed initial first-party clients
INSERT INTO public.oauth_clients (
  client_id,
  name,
  description,
  accent_color,
  redirect_uris,
  allowed_scopes,
  is_first_party,
  is_active
)
VALUES
  (
    'ekiproyale',
    'EkipRoyale',
    'Ekip ekosistemi rekabetçi oyun platformu',
    '#111111',
    ARRAY[
      'https://ekiproyale.vercel.app/auth/callback',
      'https://ekiproyale.vercel.app/callback',
      'https://ekiproyale.vercel.app',
      'http://localhost:3000/auth/callback',
      'http://localhost:3000',
      'http://localhost:5173/auth/callback',
      'http://localhost:5173',
      'http://localhost:8080/auth/callback'
    ]::text[],
    ARRAY['profile']::text[],
    true,
    true
  ),
  (
    'eauth_playground',
    'eAuth Demo',
    'eAuth OAuth 2.0 + PKCE canlı test aracı',
    '#111111',
    ARRAY[
      'https://eauth-sage.vercel.app/demo',
      'https://eauth-ekip-tech.vercel.app/demo',
      'https://eauth.vercel.app/demo',
      'http://localhost:3000/demo'
    ]::text[],
    ARRAY['profile']::text[],
    true,
    true
  )
ON CONFLICT (client_id) DO NOTHING;
