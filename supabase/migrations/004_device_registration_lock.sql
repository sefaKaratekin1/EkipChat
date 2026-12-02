-- Migration 004: Device Registration Lock (1 Account Created Per Device)
-- Run this in your Supabase SQL Editor.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS device_id text;

CREATE UNIQUE INDEX IF NOT EXISTS idx_profiles_device_id_unique
  ON public.profiles (device_id)
  WHERE device_id IS NOT NULL;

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

GRANT EXECUTE ON FUNCTION public.can_register_device(text) TO anon, authenticated;
