-- Migration 007: E2EE Message Emoji Reactions
-- Run this script once in your Supabase SQL Editor.

CREATE TABLE IF NOT EXISTS public.message_reactions (
  message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  epoch integer NOT NULL DEFAULT 1,
  ciphertext text NOT NULL,
  nonce text NOT NULL,
  msg_salt text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_message_reactions_conv
  ON public.message_reactions (conversation_id, message_id);

ALTER TABLE public.message_reactions REPLICA IDENTITY FULL;
ALTER TABLE public.message_reactions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "reactions_select_member" ON public.message_reactions;
CREATE POLICY "reactions_select_member" ON public.message_reactions
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "reactions_insert_member" ON public.message_reactions;
CREATE POLICY "reactions_insert_member" ON public.message_reactions
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
    AND EXISTS (
      SELECT 1
      FROM public.messages m
      WHERE m.id = message_id
        AND m.conversation_id = message_reactions.conversation_id
        AND NOT m.is_deleted
        AND m.message_type NOT IN ('system', 'call')
    )
  );

DROP POLICY IF EXISTS "reactions_update_own" ON public.message_reactions;
CREATE POLICY "reactions_update_own" ON public.message_reactions
  FOR UPDATE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  )
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

DROP POLICY IF EXISTS "reactions_delete_own" ON public.message_reactions;
CREATE POLICY "reactions_delete_own" ON public.message_reactions
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    AND public.is_conversation_member(conversation_id)
    AND NOT public.is_user_restricted_in_conversation(conversation_id)
  );

CREATE OR REPLACE FUNCTION public.protect_reaction_immutable_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    IF NEW.message_id IS DISTINCT FROM OLD.message_id
       OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
      RAISE EXCEPTION 'Reaction identity fields cannot be modified';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_reaction_immutable_fields ON public.message_reactions;
CREATE TRIGGER trg_protect_reaction_immutable_fields
  BEFORE UPDATE ON public.message_reactions
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_reaction_immutable_fields();

GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_reactions TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'message_reactions'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.message_reactions;
  END IF;
END $$;
