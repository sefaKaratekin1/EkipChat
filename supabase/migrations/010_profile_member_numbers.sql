-- Migration 010: Sequential Registration Member Numbers (#001, #002, ...)
-- Run this script once in your Supabase SQL Editor BEFORE releasing v1.0.16.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS member_number integer;

CREATE SEQUENCE IF NOT EXISTS public.profiles_member_number_seq
  AS integer
  START WITH 1
  INCREMENT BY 1
  OWNED BY public.profiles.member_number;

-- Backfill existing profiles in registration order (oldest user -> #001)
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

-- Assign sequential member_number server-side before insert (prevents client spoofing)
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

-- Extend profile immutability guard (Migration 006) to protect member_number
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
