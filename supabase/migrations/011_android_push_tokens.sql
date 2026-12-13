-- Migration 011: Android Push Notification Tokens (Native FCM)
-- Run this script once in your Supabase SQL Editor before enabling Android push.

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
