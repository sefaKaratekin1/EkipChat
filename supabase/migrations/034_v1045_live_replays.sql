-- Migration 034: v1.0.45 Live Stream Replays on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS is_live_replay boolean NOT NULL DEFAULT false;

ALTER TABLE public.feed_posts
  DROP CONSTRAINT IF EXISTS feed_posts_media_duration_check;

ALTER TABLE public.feed_posts
  ADD CONSTRAINT feed_posts_media_duration_check
  CHECK (
    media_duration_ms IS NULL
    OR (is_live_replay = false AND media_duration_ms BETWEEN 1 AND 31000)
    OR (is_live_replay = true AND media_duration_ms BETWEEN 1 AND 1800000)
  );
