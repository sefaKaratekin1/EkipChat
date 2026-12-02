-- Migration 003: Reliable WebRTC Call Signaling Table + Atomic Group Call Join/Leave RPCs
-- Run this in your Supabase SQL Editor.

CREATE TABLE IF NOT EXISTS public.call_signals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  call_id uuid NOT NULL REFERENCES public.call_logs(id) ON DELETE CASCADE,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  sender_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  recipient_id uuid REFERENCES public.profiles(id) ON DELETE CASCADE,
  signal_type text NOT NULL CHECK (
    signal_type IN ('join', 'peer-present', 'offer', 'answer', 'ice', 'media-state', 'leave')
  ),
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_call_signals_call_time
  ON public.call_signals (call_id, created_at ASC);

ALTER TABLE public.call_signals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "call_signals_select_member" ON public.call_signals;
CREATE POLICY "call_signals_select_member" ON public.call_signals
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversation_id));

DROP POLICY IF EXISTS "call_signals_insert_member" ON public.call_signals;
CREATE POLICY "call_signals_insert_member" ON public.call_signals
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND public.is_conversation_member(conversation_id)
  );

DROP POLICY IF EXISTS "call_signals_delete_member" ON public.call_signals;
CREATE POLICY "call_signals_delete_member" ON public.call_signals
  FOR DELETE TO authenticated
  USING (public.is_conversation_member(conversation_id));

GRANT SELECT, INSERT, DELETE ON public.call_signals TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'call_signals'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.call_signals;
  END IF;
END $$;

-- Atomic group/1-1 call join so simultaneous accepts never overwrite participant_ids
CREATE OR REPLACE FUNCTION public.join_call(p_call_id uuid)
RETURNS public.call_logs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_row public.call_logs;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_row FROM public.call_logs WHERE id = p_call_id;
  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'Call not found';
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  UPDATE public.call_logs
  SET status = CASE WHEN status = 'ringing' THEN 'active' ELSE status END,
      participant_ids = CASE
        WHEN v_me = ANY(participant_ids) THEN participant_ids
        ELSE array_append(participant_ids, v_me)
      END
  WHERE id = p_call_id
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

-- Atomic leave_call RPC
CREATE OR REPLACE FUNCTION public.leave_call(
  p_call_id uuid,
  p_final_status text DEFAULT 'ended'
)
RETURNS public.call_logs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_row public.call_logs;
  v_remaining uuid[];
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_row FROM public.call_logs WHERE id = p_call_id;
  IF v_row.id IS NULL THEN
    RETURN NULL;
  END IF;
  IF NOT public.is_conversation_member(v_row.conversation_id, v_me) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  v_remaining := array_remove(v_row.participant_ids, v_me);

  IF COALESCE(array_length(v_remaining, 1), 0) = 0
     OR (v_row.status = 'ringing' AND v_row.initiator_id = v_me) THEN
    UPDATE public.call_logs
    SET participant_ids = v_remaining,
        status = p_final_status,
        ended_at = now()
    WHERE id = p_call_id
    RETURNING * INTO v_row;

    DELETE FROM public.call_signals WHERE call_id = p_call_id;
  ELSE
    UPDATE public.call_logs
    SET participant_ids = v_remaining
    WHERE id = p_call_id
    RETURNING * INTO v_row;
  END IF;

  RETURN v_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.join_call(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.leave_call(uuid, text) TO authenticated;
