-- Migration 008: Message Delivery & Read Receipts (Server-Timestamped)
-- Run this script once in your Supabase SQL Editor.

ALTER TABLE public.conversation_members
  ADD COLUMN IF NOT EXISTS last_delivered_at timestamptz;

UPDATE public.conversation_members
SET last_delivered_at = last_read_at
WHERE last_delivered_at IS NULL;

ALTER TABLE public.conversation_members
  ALTER COLUMN last_delivered_at SET DEFAULT now();

ALTER TABLE public.conversation_members REPLICA IDENTITY FULL;

CREATE OR REPLACE FUNCTION public.mark_conversation_read(p_conv_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RETURN;
  END IF;

  UPDATE public.conversation_members
  SET last_read_at = GREATEST(last_read_at, now()),
      last_delivered_at = GREATEST(COALESCE(last_delivered_at, now()), now())
  WHERE conversation_id = p_conv_id
    AND user_id = v_me;
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_conversations_delivered(p_conv_ids uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL OR p_conv_ids IS NULL OR COALESCE(array_length(p_conv_ids, 1), 0) = 0 THEN
    RETURN;
  END IF;

  UPDATE public.conversation_members
  SET last_delivered_at = GREATEST(COALESCE(last_delivered_at, now()), now())
  WHERE user_id = v_me
    AND conversation_id = ANY(p_conv_ids);
END;
$$;

REVOKE ALL ON FUNCTION public.mark_conversation_read(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.mark_conversations_delivered(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mark_conversation_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_conversations_delivered(uuid[]) TO authenticated;
