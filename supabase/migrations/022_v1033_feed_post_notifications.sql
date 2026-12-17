-- Migration 022: v1.0.33 Follower & Close-Friends New Post Notifications

-- 1. Least-privilege service_role SELECT grants so send-android-push can resolve followers & close friends
GRANT SELECT ON public.user_follows TO service_role;
GRANT SELECT ON public.close_friends TO service_role;

-- 2. Enable Supabase Realtime on feed_posts (protected by existing can_view_feed_post RLS)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'feed_posts'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.feed_posts;
  END IF;
END $$;

-- 3. Trigger Android FCM push on new feed_posts INSERT by cloning the live webhook trigger safely
DO $$
DECLARE
  v_def text;
  v_new_def text;
BEGIN
  SELECT pg_get_triggerdef(oid)
    INTO v_def
  FROM pg_trigger
  WHERE tgrelid = 'public.messages'::regclass
    AND tgname = 'android-push-messages'
    AND NOT tgisinternal
  LIMIT 1;

  IF v_def IS NULL THEN
    RETURN;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE tgrelid = 'public.feed_posts'::regclass
      AND tgname = 'android-push-feed-posts'
      AND NOT tgisinternal
  ) THEN
    v_new_def := replace(v_def, '"android-push-messages"', '"android-push-feed-posts"');
    v_new_def := replace(v_new_def, 'ON public.messages', 'ON public.feed_posts');
    EXECUTE v_new_def;
  END IF;
END $$;
