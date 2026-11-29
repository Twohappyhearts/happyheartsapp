-- ============================================================================
-- One display name per account, and a research ID (username) that patients and
-- staff can correct.
--
-- * full_name is THE display name, shown everywhere. Patients edit it in the
--   app; staff edit it on the dashboard. display_id is retired: its values are
--   moved into full_name, and an old dashboard build that still writes it sets
--   the display name instead. Drop the column once no deployed build uses it.
-- * username is the research ID (REDCap participant_code). Patients have one;
--   Careteam/Admin accounts do not (NULL). A patient can change theirs with
--   set_my_username(); staff change it through the dashboard API. Every change
--   is written to audit_log (old -> new), so REDCap records made under the old
--   code can still be matched.
-- * Login email: changed by staff through the dashboard API (auth admin API).
-- ============================================================================

-- 1. Display name ---------------------------------------------------------------
UPDATE public.profiles
   SET full_name = left(btrim(display_id), 100)
 WHERE nullif(btrim(full_name), '') IS NULL
   AND nullif(btrim(display_id), '') IS NOT NULL;

UPDATE public.profiles SET display_id = NULL WHERE display_id IS NOT NULL;

ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_full_name_length_check;
ALTER TABLE public.profiles
    ADD CONSTRAINT profiles_full_name_length_check CHECK (char_length(full_name) <= 100);

CREATE OR REPLACE FUNCTION public.profiles_retire_display_id()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    IF nullif(btrim(NEW.display_id), '') IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.display_id IS DISTINCT FROM OLD.display_id) THEN
        NEW.full_name := left(btrim(NEW.display_id), 100);
    END IF;
    NEW.display_id := NULL;
    NEW.full_name := btrim(coalesce(NEW.full_name, ''));
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_retire_display_id ON public.profiles;
CREATE TRIGGER trg_profiles_retire_display_id
    BEFORE INSERT OR UPDATE ON public.profiles
    FOR EACH ROW EXECUTE FUNCTION public.profiles_retire_display_id();

COMMENT ON COLUMN public.profiles.full_name IS 'Display name, shown everywhere. Edited by the user (app) and by staff (dashboard).';
COMMENT ON COLUMN public.profiles.display_id IS 'Retired (2026-11-26): always NULL; writes are moved into full_name. Drop when no build uses it.';
COMMENT ON COLUMN public.profiles.username IS 'Research ID (REDCap participant_code). Patients only; NULL for Careteam/Admin.';

-- 2. Research ID: patients only ---------------------------------------------------
ALTER TABLE public.profiles ALTER COLUMN username DROP NOT NULL;

UPDATE public.profiles p
   SET username = NULL
  FROM public.account_roles ar
 WHERE ar.user_id = p.id
   AND ar.role IN ('staff', 'admin')
   AND p.username IS NOT NULL;

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_name     TEXT := left(btrim(coalesce(
                           nullif(NEW.raw_user_meta_data->>'full_name', ''),
                           nullif(NEW.raw_app_meta_data->>'display_name', ''),
                           nullif(NEW.raw_app_meta_data->>'display_id', ''),
                           '')), 100);
    v_username TEXT := btrim(coalesce(
                           nullif(NEW.raw_app_meta_data->>'username', ''),
                           NEW.raw_user_meta_data->>'username',
                           ''));
    v_phone    TEXT := public.normalize_phone(NEW.raw_user_meta_data->>'phone_number');
    v_role     TEXT := coalesce(NEW.raw_app_meta_data->>'account_role', 'patient');
    v_must     BOOLEAN := coalesce((NEW.raw_app_meta_data->>'must_change_password')::boolean, false);
BEGIN
    IF v_role NOT IN ('patient', 'staff', 'admin') THEN
        v_role := 'patient';
    END IF;

    IF v_role <> 'patient' THEN
        v_username := NULL;
    ELSIF v_username <> '' THEN
        IF v_username !~ '^[A-Za-z0-9]{3,20}$' THEN
            RAISE EXCEPTION 'username must be 3-20 letters or digits' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM public.profiles p WHERE lower(p.username) = lower(v_username)) THEN
            RAISE EXCEPTION 'username already taken' USING ERRCODE = '23505';
        END IF;
    ELSE
        v_username := public.generate_unique_username(
            CASE WHEN v_name <> '' THEN v_name
                 ELSE split_part(coalesce(NEW.email, ''), '@', 1) END
        );
    END IF;

    IF v_phone IS NOT NULL AND v_phone !~ '^\+?[0-9]{7,15}$' THEN
        v_phone := NULL;
    END IF;

    INSERT INTO public.profiles (id, full_name, username, phone)
    VALUES (NEW.id, v_name, v_username, v_phone)
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.account_roles (user_id, role, is_active, must_change_password)
    VALUES (NEW.id, v_role, true, v_must)
    ON CONFLICT (user_id) DO NOTHING;

    RETURN NEW;
END;
$$;

-- Dashboard "Add user" (service role): research ID for patients only, display name.
DROP FUNCTION IF EXISTS public.admin_provision_account(uuid, text, text, text);
CREATE FUNCTION public.admin_provision_account(
    p_user_id      UUID,
    p_username     TEXT,
    p_role         TEXT,
    p_display_name TEXT DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_username TEXT := nullif(btrim(coalesce(p_username, '')), '');
    v_name     TEXT := left(btrim(coalesce(p_display_name, '')), 100);
BEGIN
    IF p_role NOT IN ('patient', 'staff', 'admin') THEN
        RAISE EXCEPTION 'invalid role' USING ERRCODE = '22023';
    END IF;
    IF p_role = 'patient' THEN
        IF v_username IS NULL OR v_username !~ '^[A-Za-z0-9]{3,20}$' THEN
            RAISE EXCEPTION 'username must be 3-20 letters or digits' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE lower(p.username) = lower(v_username) AND p.id <> p_user_id
        ) THEN
            RAISE EXCEPTION 'username already taken' USING ERRCODE = '23505';
        END IF;
    ELSE
        v_username := NULL;
    END IF;

    UPDATE public.profiles
       SET username  = v_username,
           full_name = CASE WHEN v_name <> '' THEN v_name ELSE full_name END
     WHERE id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'profile not found' USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO public.account_roles (user_id, role, is_active, must_change_password)
    VALUES (p_user_id, p_role, true, true)
    ON CONFLICT (user_id) DO UPDATE
    SET role = EXCLUDED.role, is_active = true, must_change_password = true;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_provision_account(UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_provision_account(UUID, TEXT, TEXT, TEXT) TO service_role;

-- A patient changes their own research ID (app > Profile > Edit).
CREATE OR REPLACE FUNCTION public.set_my_username(p_username TEXT)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_new TEXT := btrim(coalesce(p_username, ''));
    v_old TEXT;
BEGIN
    IF v_uid IS NULL OR NOT public.is_active_patient() THEN
        RAISE EXCEPTION 'only active patients can change their username' USING ERRCODE = '42501';
    END IF;
    IF v_new !~ '^[A-Za-z0-9]{3,20}$' THEN
        RAISE EXCEPTION 'username must be 3-20 letters or digits' USING ERRCODE = '22023';
    END IF;

    SELECT p.username INTO v_old FROM public.profiles p WHERE p.id = v_uid FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'profile not found' USING ERRCODE = 'P0002';
    END IF;
    IF v_old IS NOT DISTINCT FROM v_new THEN
        RETURN v_new;
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE lower(p.username) = lower(v_new) AND p.id <> v_uid
    ) THEN
        RAISE EXCEPTION 'username already taken' USING ERRCODE = '23505';
    END IF;

    UPDATE public.profiles SET username = v_new WHERE id = v_uid;

    INSERT INTO public.audit_log (actor_id, actor_role, action, target_type, target_id, subject_user_id, details)
    VALUES (v_uid, 'patient', 'profile.username.change', 'profile', v_uid, v_uid,
            jsonb_build_object('from', v_old, 'to', v_new));
    RETURN v_new;
END;
$$;
REVOKE ALL ON FUNCTION public.set_my_username(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_my_username(TEXT) TO authenticated;

-- 3. Rated AI answers: show the display name ------------------------------------
DROP FUNCTION IF EXISTS public.staff_ai_rated_answers(timestamptz, text, text, integer, integer, boolean, text, timestamptz, uuid, integer);
DROP FUNCTION IF EXISTS public.ai_feedback_rated(timestamptz, text, text);

CREATE FUNCTION public.ai_feedback_rated(p_from timestamptz, p_language text, p_model text)
RETURNS TABLE(message_id uuid, conversation_id uuid, user_id uuid, answered_at timestamptz, model text,
              language text, usability smallint, safety smallint, comment text, question text, answer text,
              display_name text, username text)
LANGUAGE sql
STABLE
SET search_path = public
AS $$
    select a.message_id,
           a.conversation_id,
           a.user_id,
           a.answered_at,
           a.model,
           a.language,
           a.usability,
           a.safety,
           a.comment,
           (select string_agg(e ->> 'text', E'\n\n' order by o)
              from jsonb_array_elements(coalesce(q.parts, '[]'::jsonb)) with ordinality as x(e, o)
             where e ->> 'type' = 'text'),
           (select string_agg(e ->> 'text', E'\n\n' order by o)
              from jsonb_array_elements(coalesce(m.parts, '[]'::jsonb)) with ordinality as x(e, o)
             where e ->> 'type' = 'text'),
           nullif(btrim(p.full_name), ''),
           p.username
    from public.ai_feedback_answers(p_from, p_language, p_model) a
    join public.agent_messages m on m.id = a.message_id
    left join public.agent_messages q on q.id = coalesce(m.parent_id, m.reply_to_message_id)
    left join public.profiles p on p.id = a.user_id
    where a.rated;
$$;

CREATE FUNCTION public.staff_ai_rated_answers(
    p_from timestamptz DEFAULT NULL, p_language text DEFAULT NULL, p_model text DEFAULT NULL,
    p_usability integer DEFAULT NULL, p_safety integer DEFAULT NULL, p_with_comment boolean DEFAULT false,
    p_search text DEFAULT NULL, p_before_at timestamptz DEFAULT NULL, p_before_id uuid DEFAULT NULL,
    p_limit integer DEFAULT 20)
RETURNS TABLE(message_id uuid, conversation_id uuid, user_id uuid, answered_at timestamptz, model text,
              language text, usability smallint, safety smallint, comment text, question text, answer text,
              display_name text, username text)
LANGUAGE sql
STABLE
SET search_path = public
AS $$
    with q as (
        select case
            when nullif(btrim(p_search), '') is null then null
            else '%' || replace(replace(replace(btrim(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%'
        end as pattern
    )
    select r.*
    from public.ai_feedback_rated(p_from, p_language, p_model) r
    cross join q
    where (p_usability is null or r.usability = p_usability)
      and (p_safety is null or r.safety = p_safety)
      and (not coalesce(p_with_comment, false) or r.comment is not null)
      and (q.pattern is null or r.question ilike q.pattern or r.answer ilike q.pattern or r.comment ilike q.pattern)
      and (p_before_at is null
           or (r.answered_at, r.message_id) < (p_before_at, coalesce(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)))
    order by r.answered_at desc, r.message_id desc
    limit least(greatest(coalesce(p_limit, 20), 1), 500);
$$;

REVOKE ALL ON FUNCTION public.ai_feedback_rated(timestamptz, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ai_feedback_rated(timestamptz, text, text) TO service_role;
REVOKE ALL ON FUNCTION public.staff_ai_rated_answers(timestamptz, text, text, integer, integer, boolean, text, timestamptz, uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.staff_ai_rated_answers(timestamptz, text, text, integer, integer, boolean, text, timestamptz, uuid, integer) TO service_role;
