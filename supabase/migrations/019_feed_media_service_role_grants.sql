-- Migration 019: Least-privilege service_role grants for feed-media Edge Function
GRANT SELECT ON public.feed_posts TO service_role;
GRANT EXECUTE ON FUNCTION public.can_view_feed_post(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.is_blocked_between(uuid, uuid) TO service_role;
