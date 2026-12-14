-- Migration 013: Least-privilege service_role grants for send-android-push Edge Function
-- Ensures the server-side push Edge Function can resolve conversation recipients,
-- block/ban filters, FCM tokens, and delivery receipts.

GRANT SELECT ON public.conversations TO service_role;
GRANT SELECT, UPDATE ON public.conversation_members TO service_role;
GRANT SELECT ON public.profiles TO service_role;
GRANT SELECT ON public.user_blocks TO service_role;
GRANT SELECT ON public.group_moderation_states TO service_role;
GRANT SELECT, DELETE ON public.user_push_tokens TO service_role;
