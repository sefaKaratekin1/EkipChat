-- Migration 027: Fix missing column and service_role grants introduced in 026_v1036_schools_profanity_video.sql
-- 1. Column-level grants for `profiles.school_code` (required because 006_security_hardening.sql revoked table-level grants)
GRANT SELECT (school_code), UPDATE (school_code) ON public.profiles TO authenticated;

-- 2. Least-privilege service_role grants for `feed-media` Edge Function
GRANT SELECT ON public.feed_posts TO service_role;
GRANT SELECT ON public.profiles TO service_role;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.is_blocked_between(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.is_moderator(uuid) TO service_role;
