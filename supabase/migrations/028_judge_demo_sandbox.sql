-- 028_judge_demo_sandbox.sql
-- Restricts the public Embarko judge demo account (embarko_judge) at the Postgres trigger level
-- so it can ONLY start conversations, send messages, or place calls with sefa, osman, and afsin.
-- Enforced even through SECURITY DEFINER RPCs (create_or_get_dm, create_group_conversation).

CREATE TABLE IF NOT EXISTS public.restricted_demo_accounts (
  username text PRIMARY KEY,
  allowed_peer_usernames text[] NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.restricted_demo_accounts ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.restricted_demo_accounts FROM PUBLIC, anon, authenticated;

INSERT INTO public.restricted_demo_accounts (username, allowed_peer_usernames)
VALUES ('embarko_judge', ARRAY['sefa', 'osman', 'afsin'])
ON CONFLICT (username) DO UPDATE
SET allowed_peer_usernames = EXCLUDED.allowed_peer_usernames;

CREATE OR REPLACE FUNCTION public.is_demo_peer_allowed(
  p_demo_user_id uuid,
  p_peer_user_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_allowed text[];
  v_peer_username text;
BEGIN
  IF p_demo_user_id IS NULL OR p_peer_user_id IS NULL OR p_demo_user_id = p_peer_user_id THEN
    RETURN true;
  END IF;

  SELECT r.allowed_peer_usernames
    INTO v_allowed
  FROM public.profiles p
  JOIN public.restricted_demo_accounts r
    ON r.username = lower(p.username)
  WHERE p.id = p_demo_user_id;

  IF NOT FOUND THEN
    RETURN true;
  END IF;

  SELECT lower(username)
    INTO v_peer_username
  FROM public.profiles
  WHERE id = p_peer_user_id;

  IF v_peer_username IS NULL THEN
    RETURN false;
  END IF;

  RETURN v_peer_username = ANY(v_allowed);
END;
$$;

CREATE OR REPLACE FUNCTION public.is_demo_conversation_allowed(
  p_demo_user_id uuid,
  p_conv_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_allowed text[];
BEGIN
  IF p_demo_user_id IS NULL OR p_conv_id IS NULL THEN
    RETURN true;
  END IF;

  SELECT r.allowed_peer_usernames
    INTO v_allowed
  FROM public.profiles p
  JOIN public.restricted_demo_accounts r
    ON r.username = lower(p.username)
  WHERE p.id = p_demo_user_id;

  IF NOT FOUND THEN
    RETURN true;
  END IF;

  RETURN NOT EXISTS (
    SELECT 1
    FROM public.conversation_members cm
    JOIN public.profiles p ON p.id = cm.user_id
    WHERE cm.conversation_id = p_conv_id
      AND cm.user_id <> p_demo_user_id
      AND NOT (lower(p.username) = ANY(v_allowed))
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_demo_conversation_members()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  -- Block demo user from adding unauthorized peers or joining unauthorized groups
  IF auth.uid() IS NOT NULL AND (
    NOT public.is_demo_peer_allowed(auth.uid(), NEW.user_id)
    OR NOT public.is_demo_conversation_allowed(auth.uid(), NEW.conversation_id)
  ) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca yetkili ekip üyeleriyle (sefa, osman, afsin) sohbet başlatabilir.'
      USING ERRCODE = '42501';
  END IF;

  -- Block adding a demo account into a conversation that already contains unauthorized members
  IF NOT public.is_demo_conversation_allowed(NEW.user_id, NEW.conversation_id) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca yetkili ekip üyeleriyle (sefa, osman, afsin) sohbet başlatabilir.'
      USING ERRCODE = '42501';
  END IF;

  -- Block adding an unauthorized member into a conversation that already contains a demo account
  IF EXISTS (
    SELECT 1
    FROM public.conversation_members cm
    WHERE cm.conversation_id = NEW.conversation_id
      AND NOT public.is_demo_peer_allowed(cm.user_id, NEW.user_id)
  ) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca yetkili ekip üyeleriyle (sefa, osman, afsin) sohbet başlatabilir.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_demo_messages()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF NOT public.is_demo_conversation_allowed(NEW.sender_id, NEW.conversation_id) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca yetkili ekip üyelerine (sefa, osman, afsin) mesaj gönderebilir.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_demo_calls()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF NOT public.is_demo_conversation_allowed(NEW.initiator_id, NEW.conversation_id) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca yetkili ekip üyelerini (sefa, osman, afsin) arayabilir.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.protect_demo_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() = OLD.id AND EXISTS (
    SELECT 1
    FROM public.restricted_demo_accounts r
    WHERE r.username = lower(OLD.username)
  ) THEN
    IF TG_OP = 'DELETE' THEN
      RAISE EXCEPTION 'Demo hesabı silinemez.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.username IS DISTINCT FROM OLD.username
       OR NEW.display_name IS DISTINCT FROM OLD.display_name
       OR NEW.bio IS DISTINCT FROM OLD.bio
       OR NEW.avatar_url IS DISTINCT FROM OLD.avatar_url
       OR NEW.school_code IS DISTINCT FROM OLD.school_code THEN
      RAISE EXCEPTION 'Demo hesap profili değiştirilemez.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_demo_conversation_members ON public.conversation_members;
CREATE TRIGGER trg_enforce_demo_conversation_members
  BEFORE INSERT ON public.conversation_members
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_demo_conversation_members();

DROP TRIGGER IF EXISTS trg_enforce_demo_messages ON public.messages;
CREATE TRIGGER trg_enforce_demo_messages
  BEFORE INSERT ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_demo_messages();

DROP TRIGGER IF EXISTS trg_enforce_demo_calls ON public.call_logs;
CREATE TRIGGER trg_enforce_demo_calls
  BEFORE INSERT ON public.call_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_demo_calls();

DROP TRIGGER IF EXISTS trg_protect_demo_profile ON public.profiles;
CREATE TRIGGER trg_protect_demo_profile
  BEFORE UPDATE OR DELETE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_demo_profile();
