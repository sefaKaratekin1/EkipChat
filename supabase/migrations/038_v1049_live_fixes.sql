-- Migration 038: v1.0.49 - Live stream service_role grants, join_live_stream hardening, cleanup
-- Ensures service_role privileges match across all live_stream_* tables and closes stale WebRTC streams.

GRANT ALL ON public.live_stream_viewers TO service_role;
GRANT ALL ON public.live_stream_messages TO service_role;
GRANT ALL ON public.live_stream_signals TO service_role;

-- Harden join_live_stream with explicit row verification and clean errors
CREATE OR REPLACE FUNCTION public.join_live_stream(p_stream_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_stream public.live_streams%ROWTYPE;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Oturum açmanız gerekiyor.' USING ERRCODE = '42501';
  END IF;

  IF p_stream_id IS NULL THEN
    RAISE EXCEPTION 'Bu canlı yayın sona ermiş veya bulunamadı.';
  END IF;

  SELECT * INTO v_stream
  FROM public.live_streams
  WHERE id = p_stream_id;

  IF NOT FOUND OR v_stream.status <> 'live' THEN
    RAISE EXCEPTION 'Bu canlı yayın sona ermiş veya bulunamadı.';
  END IF;

  IF NOT public.can_view_live_stream(
    v_stream.host_id, v_stream.visibility, v_stream.school_scope, v_stream.school_code, v_me
  ) THEN
    RAISE EXCEPTION 'Bu canlı yayına erişim izniniz yok.' USING ERRCODE = '42501';
  END IF;

  IF v_me <> v_stream.host_id THEN
    INSERT INTO public.live_stream_viewers (stream_id, viewer_id, joined_at, last_seen_at, left_at)
    VALUES (p_stream_id, v_me, now(), now(), NULL)
    ON CONFLICT (stream_id, viewer_id)
    DO UPDATE SET
      last_seen_at = now(),
      left_at = NULL;
  END IF;

  SELECT * INTO v_stream
  FROM public.live_streams
  WHERE id = p_stream_id;

  RETURN to_jsonb(v_stream);
END;
$$;

GRANT EXECUTE ON FUNCTION public.join_live_stream(uuid) TO authenticated;

-- Clean up stale stuck WebRTC stream
UPDATE public.live_streams
SET status = 'ended',
    ended_at = now(),
    viewer_count = 0
WHERE id = '470df826-dca3-42e3-998a-170f5b8d7df6'
  AND status = 'live';
