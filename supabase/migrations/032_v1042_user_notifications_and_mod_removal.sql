-- Migration 032: v1.0.42 Persistent User Notifications & Moderator Post Removal Notice
-- Supports exact notification messages for reposts, feed mentions, and report-driven mod removals.

CREATE TABLE IF NOT EXISTS public.user_notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  actor_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  notif_type text NOT NULL,
  title text NOT NULL DEFAULT 'EkipChat',
  body text NOT NULL,
  post_id uuid REFERENCES public.feed_posts(id) ON DELETE SET NULL,
  read_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_user_notifications_recipient_unread
  ON public.user_notifications (recipient_id, created_at DESC)
  WHERE read_at IS NULL;

ALTER TABLE public.user_notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "user_notifications_select_own" ON public.user_notifications;
CREATE POLICY "user_notifications_select_own" ON public.user_notifications
  FOR SELECT TO authenticated
  USING ((select auth.uid()) = recipient_id);

DROP POLICY IF EXISTS "user_notifications_update_own_read" ON public.user_notifications;
CREATE POLICY "user_notifications_update_own_read" ON public.user_notifications
  FOR UPDATE TO authenticated
  USING ((select auth.uid()) = recipient_id)
  WITH CHECK ((select auth.uid()) = recipient_id);

GRANT SELECT, UPDATE (read_at) ON public.user_notifications TO authenticated;
GRANT SELECT ON public.user_notifications TO service_role;

-- Enable Supabase Realtime on user_notifications
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'user_notifications'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.user_notifications;
  END IF;
END $$;

-- Clone push webhook trigger onto user_notifications for closed-app FCM/Web Push delivery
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
    WHERE tgrelid = 'public.user_notifications'::regclass
      AND tgname = 'android-push-user-notifications'
      AND NOT tgisinternal
  ) THEN
    v_new_def := replace(v_def, '"android-push-messages"', '"android-push-user-notifications"');
    v_new_def := replace(v_new_def, 'ON public.messages', 'ON public.user_notifications');
    EXECUTE v_new_def;
  END IF;
END $$;

-- Update mod_review_feed_post so deleting a reported post notifies its author with the moderator's name
CREATE OR REPLACE FUNCTION public.mod_review_feed_post(
  p_post_id uuid,
  p_action text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_me uuid := auth.uid();
  v_action text := lower(trim(COALESCE(p_action, '')));
  v_post record;
  v_mod_name text;
  v_subject_noun text;
  v_body text;
BEGIN
  IF v_me IS NULL OR NOT public.is_moderator(v_me) THEN
    RAISE EXCEPTION 'Yalnızca moderatörler inceleme işlemi yapabilir.' USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('app.bypass_mod_guard', 'on', true);

  IF v_action = 'approve' THEN
    UPDATE public.feed_posts
    SET moderation_status = 'approved',
        report_count = 0,
        reviewed_by = v_me,
        reviewed_at = now(),
        updated_at = now()
    WHERE id = p_post_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Gönderi bulunamadı.';
    END IF;

    UPDATE public.feed_post_reports
    SET status = 'dismissed'
    WHERE post_id = p_post_id
      AND status = 'open';

    RETURN jsonb_build_object('action', 'approved');
  ELSIF v_action = 'delete' THEN
    SELECT p.id, p.author_id, p.media_type
      INTO v_post
    FROM public.feed_posts p
    WHERE p.id = p_post_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Gönderi bulunamadı.';
    END IF;

    SELECT COALESCE(NULLIF(trim(display_name), ''), '@' || username, 'Moderatör')
      INTO v_mod_name
    FROM public.profiles
    WHERE id = v_me;

    v_mod_name := COALESCE(NULLIF(trim(v_mod_name), ''), 'Moderatör');

    DELETE FROM public.feed_posts
    WHERE id = p_post_id;

    IF v_post.author_id IS NOT NULL AND v_post.author_id <> v_me THEN
      v_subject_noun := CASE v_post.media_type
        WHEN 'video' THEN 'Videonuz'
        WHEN 'image' THEN 'Fotoğrafınız'
        ELSE 'Gönderiniz'
      END;
      v_body := format(
        '%s uygulama içi standartlara uymadığı için akıştan şikayetler üzerine %s tarafından kaldırıldı',
        v_subject_noun,
        v_mod_name
      );

      INSERT INTO public.user_notifications (
        recipient_id,
        actor_id,
        notif_type,
        title,
        body,
        post_id
      ) VALUES (
        v_post.author_id,
        v_me,
        'mod_post_removed',
        'EkipChat',
        v_body,
        NULL
      );
    END IF;

    RETURN jsonb_build_object('action', 'deleted');
  ELSE
    RAISE EXCEPTION 'Geçersiz moderasyon işlemi.';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.mod_review_feed_post(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_review_feed_post(uuid, text) TO authenticated;
