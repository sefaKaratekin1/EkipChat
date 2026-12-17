-- Migration 021: v1.0.30 Social Feed Realtime & Android FCM Push Triggers

-- 1. Least-privilege service_role SELECT grants so send-android-push can resolve feed authors & comments
GRANT SELECT ON public.feed_posts TO service_role;
GRANT SELECT ON public.feed_comments TO service_role;
GRANT SELECT ON public.feed_likes TO service_role;
GRANT SELECT ON public.feed_comment_likes TO service_role;

-- 2. Enable Supabase Realtime on feed_likes, feed_comments, feed_comment_likes
DO $$
DECLARE
  v_tbl text;
BEGIN
  FOREACH v_tbl IN ARRAY ARRAY['feed_likes', 'feed_comments', 'feed_comment_likes']
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = v_tbl
    ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_tbl);
    END IF;
  END LOOP;
END $$;

-- 3. Trigger Android FCM push on social events by cloning the live webhook header config safely
DO $$
DECLARE
  v_def text;
  v_new_def text;
  v_spec record;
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

  FOR v_spec IN
    SELECT * FROM (
      VALUES
        ('android-push-feed-likes', 'feed_likes'),
        ('android-push-feed-comments', 'feed_comments'),
        ('android-push-feed-comment-likes', 'feed_comment_likes')
    ) AS specs(trg_name, tbl_name)
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_trigger
      WHERE tgrelid = ('public.' || v_spec.tbl_name)::regclass
        AND tgname = v_spec.trg_name
        AND NOT tgisinternal
    ) THEN
      v_new_def := replace(v_def, '"android-push-messages"', format('"%s"', v_spec.trg_name));
      v_new_def := replace(v_new_def, 'ON public.messages', format('ON public.%I', v_spec.tbl_name));
      EXECUTE v_new_def;
    END IF;
  END LOOP;
END $$;
