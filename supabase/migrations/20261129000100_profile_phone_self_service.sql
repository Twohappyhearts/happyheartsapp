-- ============================================================================
-- Phone number in the app (2026-11-29): a person can change or remove their own phone number
-- (Profile > Edit profile). Stored like the dashboard stores it (optional "+" then digits;
-- 7-15 digits). A change a person makes to their own number is logged, without the numbers.
-- ============================================================================

GRANT UPDATE (phone) ON public.profiles TO authenticated;

-- Same rule as the app, sign-up and the dashboard (cleanPhone): '' = no number.
CREATE OR REPLACE FUNCTION public.profiles_phone_normalize()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
    v_raw    TEXT := btrim(coalesce(NEW.phone, ''));
    v_digits TEXT;
BEGIN
    IF v_raw = '' THEN
        NEW.phone := NULL;
        RETURN NEW;
    END IF;
    v_digits := regexp_replace(v_raw, '[^0-9]', '', 'g');
    IF v_raw !~ '^\+?[0-9 ().-]+$' OR char_length(v_digits) NOT BETWEEN 7 AND 15 THEN
        RAISE EXCEPTION 'invalid phone number' USING ERRCODE = '23514';
    END IF;
    NEW.phone := (CASE WHEN v_raw LIKE '+%' THEN '+' ELSE '' END) || v_digits;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_profiles_phone_normalize ON public.profiles;
CREATE TRIGGER trg_profiles_phone_normalize
    BEFORE UPDATE OF phone ON public.profiles
    FOR EACH ROW WHEN (OLD.phone IS DISTINCT FROM NEW.phone)
    EXECUTE FUNCTION public.profiles_phone_normalize();

-- A person changed their own number (dashboard edits go through the secret key, not here).
CREATE OR REPLACE FUNCTION public.profiles_phone_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid  UUID := auth.uid();
    v_role TEXT;
BEGIN
    IF v_uid IS NULL OR v_uid <> NEW.id THEN
        RETURN NULL;
    END IF;
    SELECT ar.role INTO v_role FROM public.account_roles ar WHERE ar.user_id = v_uid;
    INSERT INTO public.audit_log (actor_id, actor_role, action, target_type, target_id, subject_user_id, details)
    VALUES (v_uid, coalesce(v_role, 'patient'), 'profile.phone_change', 'profile', NEW.id, NEW.id,
            jsonb_build_object('removed', NEW.phone IS NULL));
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS trg_profiles_phone_audit ON public.profiles;
CREATE TRIGGER trg_profiles_phone_audit
    AFTER UPDATE OF phone ON public.profiles
    FOR EACH ROW WHEN (OLD.phone IS DISTINCT FROM NEW.phone)
    EXECUTE FUNCTION public.profiles_phone_audit();

REVOKE ALL ON FUNCTION public.profiles_phone_normalize() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.profiles_phone_audit() FROM PUBLIC, anon, authenticated;
