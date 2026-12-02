-- Migration 002: Profile Avatars + In-App Update Releases (Critical & Optional)
-- Run this in your Supabase SQL Editor if you already ran 001_init.sql.

-- 1. Profile avatar URL column
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS avatar_url text;

-- 2. Public avatars storage bucket (users can only upload/edit their own folder)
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

-- 3. In-app release/update control table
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
