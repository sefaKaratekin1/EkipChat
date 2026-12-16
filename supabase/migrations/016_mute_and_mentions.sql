-- Migration 016: Group/Chat Mute (`muted_until`) and E2EE-Compatible `@Mention` Notifications
-- Mentioned users receive push & in-app notifications even when the conversation is muted.

-- 1. Per-member conversation mute timestamp (NULL = not muted, far-future = muted indefinitely)
ALTER TABLE public.conversation_members
  ADD COLUMN IF NOT EXISTS muted_until timestamptz;

-- 2. Mentioned user IDs metadata on messages (ciphertext stays 100% E2EE)
ALTER TABLE public.messages
  ADD COLUMN IF NOT EXISTS mentioned_user_ids uuid[] NOT NULL DEFAULT '{}'::uuid[];

CREATE INDEX IF NOT EXISTS idx_messages_mentioned_users
  ON public.messages USING gin (mentioned_user_ids);

-- 3. Parameterized RPC for toggling/setting caller's mute state on a conversation
CREATE OR REPLACE FUNCTION public.set_conversation_mute(
  p_conv_id uuid,
  p_muted_until timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.is_conversation_member(p_conv_id, v_me) THEN
    RAISE EXCEPTION 'Bu sohbetin üyesi değilsiniz.';
  END IF;

  UPDATE public.conversation_members
  SET muted_until = p_muted_until
  WHERE conversation_id = p_conv_id
    AND user_id = v_me;
END;
$$;

REVOKE ALL ON FUNCTION public.set_conversation_mute(uuid, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_conversation_mute(uuid, timestamptz) TO authenticated;
