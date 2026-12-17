-- Migration 023: v1.0.34 Background Web Push (VAPID + Subscriptions) & Mod Ticket Push Trigger

-- 1. Server-managed VAPID P-256 keypair storage (service_role only; public key exposed via RPC)
CREATE TABLE IF NOT EXISTS public.web_push_vapid_keys (
  id text PRIMARY KEY DEFAULT 'default' CHECK (id = 'default'),
  public_key text NOT NULL,
  private_jwk jsonb NOT NULL,
  subject text NOT NULL DEFAULT 'mailto:support@ekipchat.app',
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.web_push_vapid_keys ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.web_push_vapid_keys FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.web_push_vapid_keys TO service_role;

CREATE OR REPLACE FUNCTION public.get_web_push_public_key()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT k.public_key
  FROM public.web_push_vapid_keys k
  WHERE k.id = 'default'
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_web_push_public_key() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_web_push_public_key() TO authenticated;

-- 2. Web Push Subscriptions (iOS 16.4+ PWA & Desktop browsers)
CREATE TABLE IF NOT EXISTS public.web_push_subscriptions (
  endpoint text PRIMARY KEY CHECK (
    char_length(endpoint) BETWEEN 20 AND 2048
    AND endpoint ~ '^https://'
  ),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  p256dh text NOT NULL CHECK (char_length(p256dh) BETWEEN 40 AND 256),
  auth text NOT NULL CHECK (char_length(auth) BETWEEN 16 AND 128),
  device_id text,
  user_agent text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_web_push_subscriptions_user_id
  ON public.web_push_subscriptions (user_id);

ALTER TABLE public.web_push_subscriptions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.web_push_subscriptions FROM PUBLIC, anon, authenticated;
GRANT SELECT, DELETE ON public.web_push_subscriptions TO service_role;

CREATE OR REPLACE FUNCTION public.register_web_push_subscription(
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_device_id text DEFAULT NULL,
  p_user_agent text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_endpoint text := trim(COALESCE(p_endpoint, ''));
  v_p256dh text := trim(COALESCE(p_p256dh, ''));
  v_auth text := trim(COALESCE(p_auth, ''));
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF char_length(v_endpoint) < 20 OR char_length(v_endpoint) > 2048 OR v_endpoint !~ '^https://' THEN
    RAISE EXCEPTION 'Invalid Web Push endpoint';
  END IF;
  IF char_length(v_p256dh) < 40 OR char_length(v_p256dh) > 256 THEN
    RAISE EXCEPTION 'Invalid p256dh key';
  END IF;
  IF char_length(v_auth) < 16 OR char_length(v_auth) > 128 THEN
    RAISE EXCEPTION 'Invalid auth secret';
  END IF;

  INSERT INTO public.web_push_subscriptions (
    endpoint,
    user_id,
    p256dh,
    auth,
    device_id,
    user_agent,
    created_at,
    updated_at
  ) VALUES (
    v_endpoint,
    v_uid,
    v_p256dh,
    v_auth,
    NULLIF(trim(COALESCE(p_device_id, '')), ''),
    LEFT(NULLIF(trim(COALESCE(p_user_agent, '')), ''), 240),
    now(),
    now()
  )
  ON CONFLICT (endpoint) DO UPDATE
  SET user_id = EXCLUDED.user_id,
      p256dh = EXCLUDED.p256dh,
      auth = EXCLUDED.auth,
      device_id = EXCLUDED.device_id,
      user_agent = EXCLUDED.user_agent,
      updated_at = now();
END;
$$;

REVOKE ALL ON FUNCTION public.register_web_push_subscription(text, text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_web_push_subscription(text, text, text, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.unregister_web_push_subscription(
  p_endpoint text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_endpoint text := trim(COALESCE(p_endpoint, ''));
BEGIN
  IF v_uid IS NULL OR char_length(v_endpoint) < 20 THEN
    RETURN;
  END IF;

  DELETE FROM public.web_push_subscriptions
  WHERE endpoint = v_endpoint
    AND user_id = v_uid;
END;
$$;

REVOKE ALL ON FUNCTION public.unregister_web_push_subscription(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.unregister_web_push_subscription(text) TO authenticated;

-- 3. Least-privilege service_role SELECT grants & webhook trigger for Mod Ticket pushes
GRANT SELECT ON public.support_tickets TO service_role;
GRANT SELECT ON public.profiles TO service_role;

DO $$
DECLARE
  v_def text;
  v_new_def text;
BEGIN
  SELECT pg_get_triggerdef(oid)
    INTO v_def
  FROM pg_trigger
  WHERE tgrelid = 'public.messages'::regclass
    AND tgname = 'android-push-messages'
    AND NOT tgisinternal
  LIMIT 1;

  IF v_def IS NULL THEN
    RETURN;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE tgrelid = 'public.support_tickets'::regclass
      AND tgname = 'android-push-support-tickets'
      AND NOT tgisinternal
  ) THEN
    v_new_def := replace(v_def, '"android-push-messages"', '"android-push-support-tickets"');
    v_new_def := replace(v_new_def, 'ON public.messages', 'ON public.support_tickets');
    EXECUTE v_new_def;
  END IF;
END $$;
