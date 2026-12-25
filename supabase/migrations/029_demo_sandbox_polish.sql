-- 029_demo_sandbox_polish.sql
-- Shortens demo sandbox error messages to clean, user-friendly Turkish text
-- and prevents password / key-vault modification on restricted demo accounts.

CREATE OR REPLACE FUNCTION public.enforce_demo_conversation_members()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND (
    NOT public.is_demo_peer_allowed(auth.uid(), NEW.user_id)
    OR NOT public.is_demo_conversation_allowed(auth.uid(), NEW.conversation_id)
  ) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca moderatörlerle sohbet başlatabilir.'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_demo_conversation_allowed(NEW.user_id, NEW.conversation_id) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca moderatörlerle sohbet başlatabilir.'
      USING ERRCODE = '42501';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.conversation_members cm
    WHERE cm.conversation_id = NEW.conversation_id
      AND NOT public.is_demo_peer_allowed(cm.user_id, NEW.user_id)
  ) THEN
    RAISE EXCEPTION 'Demo hesabı yalnızca moderatörlerle sohbet başlatabilir.'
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
    RAISE EXCEPTION 'Demo hesabı yalnızca moderatörlere mesaj gönderebilir.'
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
    RAISE EXCEPTION 'Demo hesabı yalnızca moderatörleri arayabilir.'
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

    IF OLD.vault_salt IS NOT NULL AND NEW.vault_salt IS DISTINCT FROM OLD.vault_salt THEN
      RAISE EXCEPTION 'Demo hesabının şifresi değiştirilemez.'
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

CREATE OR REPLACE FUNCTION public.protect_demo_key_vault()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() = OLD.user_id AND EXISTS (
    SELECT 1
    FROM public.profiles p
    JOIN public.restricted_demo_accounts r
      ON r.username = lower(p.username)
    WHERE p.id = OLD.user_id
  ) THEN
    RAISE EXCEPTION 'Demo hesabının şifresi değiştirilemez.'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_demo_key_vault ON public.user_key_vaults;
CREATE TRIGGER trg_protect_demo_key_vault
  BEFORE UPDATE OR DELETE ON public.user_key_vaults
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_demo_key_vault();
