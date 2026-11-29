-- ============================================================================
-- Care Team chat (2026-11-28):
--   1. A participant can have several conversations with the research team, by topic, like
--      the AI Assist chat. The whole research team (Careteam/Admin) sees and answers all of
--      them. Title: set by the participant or the team; until then the start of the first
--      message. A participant may delete a conversation: it leaves the app, but the research
--      team still reads it (marked deleted) and nobody can write in it any more.
--   2. A participant can delete (recall) their own message for 5 minutes after sending.
--      The research team still removes participants' messages at any time, with a reason.
--   3. A message can be edited at most 10 times (still within 15 minutes of sending).
-- ============================================================================

-- 1. Conversations ---------------------------------------------------------------------------
DROP INDEX IF EXISTS public.idx_conversations_patient_unique;

ALTER TABLE public.conversations
    ADD COLUMN IF NOT EXISTS title      TEXT,
    ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_by UUID REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.conversations DROP CONSTRAINT IF EXISTS conversations_title_length;
ALTER TABLE public.conversations
    ADD CONSTRAINT conversations_title_length CHECK (title IS NULL OR char_length(title) BETWEEN 1 AND 80);
CREATE INDEX IF NOT EXISTS idx_conversations_patient
    ON public.conversations (patient_id, last_message_at DESC NULLS LAST);
COMMENT ON COLUMN public.conversations.title IS
    'Set by the participant or the research team. NULL: shown as the start of the first message.';
COMMENT ON COLUMN public.conversations.deleted_at IS
    'Deleted by the participant: gone from the app; the research team can still read it, nobody can write in it.';
GRANT SELECT (title, created_by, deleted_at, deleted_by) ON public.conversations TO authenticated;

-- Participants see only their conversations that they have not deleted.
DROP POLICY IF EXISTS conversations_select_own_patient ON public.conversations;
CREATE POLICY conversations_select_own_patient ON public.conversations
    FOR SELECT TO authenticated
    USING (patient_id = auth.uid() AND deleted_at IS NULL AND public.is_active_patient());

-- Messages of a deleted conversation: the research team only.
CREATE OR REPLACE FUNCTION public.can_access_conversation(p_conversation_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.account_roles ar
        WHERE ar.user_id = auth.uid()
          AND ar.is_active = true
          AND (
              ar.role IN ('staff', 'admin')
              OR (
                  ar.role = 'patient'
                  AND EXISTS (
                      SELECT 1 FROM public.conversations c
                      WHERE c.id = p_conversation_id
                        AND c.patient_id = auth.uid()
                        AND c.deleted_at IS NULL
                  )
              )
          )
    );
$$;

-- The title a conversation is shown with: its own, else the start of its first message.
CREATE OR REPLACE FUNCTION public.chat_conversation_title(p_conversation_id uuid, p_title text)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT coalesce(
        p_title,
        (SELECT left(regexp_replace(btrim(m.content), '\s+', ' ', 'g'), 60)
           FROM public.chat_messages m
          WHERE m.conversation_id = p_conversation_id AND m.deleted_at IS NULL AND btrim(m.content) <> ''
          ORDER BY m.created_at, m.id
          LIMIT 1)
    );
$$;
REVOKE ALL ON FUNCTION public.chat_conversation_title(uuid, text) FROM PUBLIC, anon, authenticated;

-- Participant: my conversations, most recent first.
CREATE OR REPLACE FUNCTION public.list_my_conversations()
RETURNS TABLE(id uuid, title text, custom_title boolean, created_at timestamptz, last_message_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT c.id,
           public.chat_conversation_title(c.id, c.title),
           c.title IS NOT NULL,
           c.created_at,
           c.last_message_at
      FROM public.conversations c
     WHERE c.patient_id = auth.uid()
       AND c.deleted_at IS NULL
       AND public.is_active_patient()
     ORDER BY coalesce(c.last_message_at, c.created_at) DESC, c.created_at DESC;
$$;
REVOKE ALL ON FUNCTION public.list_my_conversations() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_my_conversations() TO authenticated;

-- Participant: a new conversation (the app creates it when its first message is sent).
CREATE OR REPLACE FUNCTION public.create_my_conversation(p_title text DEFAULT NULL)
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_uid   UUID := auth.uid();
    v_title TEXT := nullif(btrim(coalesce(p_title, '')), '');
    v_conv  public.conversations;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'not authenticated' USING ERRCODE = '28000';
    END IF;
    IF NOT public.is_active_patient() THEN
        RAISE EXCEPTION 'only active patients own a conversation' USING ERRCODE = '42501';
    END IF;
    IF v_title IS NOT NULL AND char_length(v_title) > 80 THEN
        RAISE EXCEPTION 'title too long' USING ERRCODE = '23514';
    END IF;
    -- A stuck button cannot flood the list.
    IF (SELECT count(*) FROM public.conversations c
         WHERE c.patient_id = v_uid AND c.created_at > now() - interval '1 hour') >= 20 THEN
        RAISE EXCEPTION 'too many new conversations, please wait a little'
            USING ERRCODE = 'P0001', HINT = 'rate_limited';
    END IF;
    INSERT INTO public.conversations (patient_id, title, created_by)
    VALUES (v_uid, v_title, v_uid)
    RETURNING * INTO v_conv;
    RETURN v_conv;
END;
$$;
REVOKE ALL ON FUNCTION public.create_my_conversation(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_my_conversation(text) TO authenticated;

-- Participant (own, not deleted) or research team: rename; NULL or '' = back to the default.
CREATE OR REPLACE FUNCTION public.rename_conversation(p_conversation_id uuid, p_title text)
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_title TEXT := nullif(btrim(coalesce(p_title, '')), '');
    v_conv  public.conversations;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'not authenticated' USING ERRCODE = '28000';
    END IF;
    IF v_title IS NOT NULL AND char_length(v_title) > 80 THEN
        RAISE EXCEPTION 'title too long' USING ERRCODE = '23514';
    END IF;
    IF NOT public.is_active_staff() AND NOT EXISTS (
        SELECT 1 FROM public.conversations c
         WHERE c.id = p_conversation_id AND c.patient_id = auth.uid() AND c.deleted_at IS NULL
           AND public.is_active_patient()
    ) THEN
        RAISE EXCEPTION 'conversation not found' USING ERRCODE = 'P0002';
    END IF;
    UPDATE public.conversations c SET title = v_title
     WHERE c.id = p_conversation_id
    RETURNING * INTO v_conv;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'conversation not found' USING ERRCODE = 'P0002';
    END IF;
    RETURN v_conv;
END;
$$;
REVOKE ALL ON FUNCTION public.rename_conversation(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rename_conversation(uuid, text) TO authenticated;

-- Participant: delete one of my conversations (the research team keeps it; logged).
CREATE OR REPLACE FUNCTION public.delete_my_conversation(p_conversation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_uid UUID := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'not authenticated' USING ERRCODE = '28000';
    END IF;
    IF NOT public.is_active_patient() THEN
        RAISE EXCEPTION 'only active patients own a conversation' USING ERRCODE = '42501';
    END IF;
    UPDATE public.conversations c
       SET deleted_at = now(), deleted_by = v_uid
     WHERE c.id = p_conversation_id AND c.patient_id = v_uid AND c.deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'conversation not found' USING ERRCODE = 'P0002';
    END IF;
    INSERT INTO public.audit_log (actor_id, actor_role, action, target_type, target_id, subject_user_id, details)
    VALUES (v_uid, 'patient', 'chat_conversation.delete', 'conversation', p_conversation_id, v_uid, '{}'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.delete_my_conversation(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_conversation(uuid) TO authenticated;

-- Older app builds (one conversation): the participant's most recent conversation, or a new one.
CREATE OR REPLACE FUNCTION public.get_or_create_my_conversation()
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_uid  UUID := auth.uid();
    v_conv public.conversations;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'not authenticated' USING ERRCODE = '28000';
    END IF;
    IF NOT public.is_active_patient() THEN
        RAISE EXCEPTION 'only active patients own a conversation' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid) THEN
        RAISE EXCEPTION 'profile missing' USING ERRCODE = 'P0002';
    END IF;
    -- Concurrent first calls create one conversation, not two.
    PERFORM pg_advisory_xact_lock(hashtext('conversation:' || v_uid::text));
    SELECT * INTO v_conv FROM public.conversations c
     WHERE c.patient_id = v_uid AND c.deleted_at IS NULL
     ORDER BY coalesce(c.last_message_at, c.created_at) DESC, c.created_at DESC
     LIMIT 1;
    IF NOT FOUND THEN
        INSERT INTO public.conversations (patient_id, created_by) VALUES (v_uid, v_uid)
        RETURNING * INTO v_conv;
    END IF;
    RETURN v_conv;
END;
$$;

-- Research team "message this participant": their most recent conversation, or a new one.
CREATE OR REPLACE FUNCTION public.staff_get_or_create_conversation(p_patient_id uuid)
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conv public.conversations;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'not authenticated' USING ERRCODE = '28000';
    END IF;
    IF NOT public.is_active_staff() THEN
        RAISE EXCEPTION 'staff only' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.account_roles ar JOIN public.profiles p ON p.id = ar.user_id
         WHERE ar.user_id = p_patient_id AND ar.role = 'patient' AND ar.is_active = true
    ) THEN
        RAISE EXCEPTION 'not an active patient' USING ERRCODE = 'P0002';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('conversation:' || p_patient_id::text));
    SELECT * INTO v_conv FROM public.conversations c
     WHERE c.patient_id = p_patient_id AND c.deleted_at IS NULL
     ORDER BY coalesce(c.last_message_at, c.created_at) DESC, c.created_at DESC
     LIMIT 1;
    IF NOT FOUND THEN
        INSERT INTO public.conversations (patient_id, created_by) VALUES (p_patient_id, auth.uid())
        RETURNING * INTO v_conv;
    END IF;
    RETURN v_conv;
END;
$$;

-- New-message picker: each participant with their most recent (not deleted) conversation.
CREATE OR REPLACE FUNCTION public.staff_list_patients()
RETURNS TABLE(id uuid, full_name text, username text, conversation_id uuid, last_message_at timestamp with time zone)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT public.is_active_staff() THEN
        RAISE EXCEPTION 'staff only' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT p.id, p.full_name, p.username, lc.id, lc.last_message_at
      FROM public.profiles p
      JOIN public.account_roles ar ON ar.user_id = p.id
      LEFT JOIN LATERAL (
          SELECT c.id, c.last_message_at
            FROM public.conversations c
           WHERE c.patient_id = p.id AND c.deleted_at IS NULL
           ORDER BY coalesce(c.last_message_at, c.created_at) DESC, c.created_at DESC
           LIMIT 1
      ) lc ON true
     WHERE ar.role = 'patient' AND ar.is_active = true
     ORDER BY lc.last_message_at DESC NULLS LAST, lower(coalesce(nullif(p.full_name, ''), p.username));
END;
$$;

-- 2 + 3. Messages ------------------------------------------------------------------------------
ALTER TABLE public.chat_messages ADD COLUMN IF NOT EXISTS edit_count INTEGER NOT NULL DEFAULT 0;
COMMENT ON COLUMN public.chat_messages.edit_count IS 'Times the sender edited it (at most 10).';
UPDATE public.chat_messages m
   SET edit_count = r.n
  FROM (SELECT message_id, count(*)::int AS n FROM public.chat_message_revisions
         WHERE action = 'edit' GROUP BY message_id) r
 WHERE r.message_id = m.id AND m.edit_count <> r.n;
GRANT SELECT (edit_count) ON public.chat_messages TO authenticated;

-- Research team: every conversation (deleted ones too) with its title and last message.
CREATE OR REPLACE FUNCTION public.staff_list_conversations(p_conversation_id uuid DEFAULT NULL, p_limit integer DEFAULT 500)
RETURNS TABLE(id uuid, patient_id uuid, full_name text, username text, title text, custom_title boolean,
              created_at timestamptz, last_message_at timestamptz, deleted_at timestamptz, last_message jsonb)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT c.id,
           c.patient_id,
           p.full_name,
           p.username,
           public.chat_conversation_title(c.id, c.title),
           c.title IS NOT NULL,
           c.created_at,
           c.last_message_at,
           c.deleted_at,
           (SELECT to_jsonb(l) FROM (
                SELECT m.id, m.conversation_id, m.sender_id, m.sender_role, m.content, m.created_at,
                       m.edited_at, m.deleted_at, m.deleted_by_role, m.purged_at, m.edit_count
                  FROM public.chat_messages m
                 WHERE m.conversation_id = c.id
                 ORDER BY m.created_at DESC, m.id DESC
                 LIMIT 1) l)
      FROM public.conversations c
      LEFT JOIN public.profiles p ON p.id = c.patient_id
     WHERE public.is_active_staff()
       AND (p_conversation_id IS NULL OR c.id = p_conversation_id)
     ORDER BY coalesce(c.last_message_at, c.created_at) DESC, c.created_at DESC
     LIMIT least(greatest(coalesce(p_limit, 500), 1), 1000);
$$;
REVOKE ALL ON FUNCTION public.staff_list_conversations(uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_list_conversations(uuid, integer) TO authenticated;

-- New messages: server-assigned fields, and nothing new in a deleted conversation.
CREATE OR REPLACE FUNCTION public.enforce_chat_message_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_uid     UUID := auth.uid();
    v_role    TEXT;
    v_active  BOOLEAN;
    v_patient UUID;
    v_deleted TIMESTAMPTZ;
BEGIN
    IF TG_OP = 'UPDATE' OR TG_OP = 'DELETE' THEN
        IF v_uid IS NOT NULL
           AND pg_trigger_depth() <= 1
           AND NOT (TG_OP = 'UPDATE' AND current_setting('app.chat_message_write', true) = 'on') THEN
            RAISE EXCEPTION 'chat messages cannot be edited or deleted';
        END IF;
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
    END IF;

    IF v_uid IS NULL THEN RETURN NEW; END IF;

    SELECT ar.role, ar.is_active INTO v_role, v_active
      FROM public.account_roles ar WHERE ar.user_id = v_uid;
    IF v_role IS NULL OR v_active IS NOT TRUE THEN
        RAISE EXCEPTION 'account is not active';
    END IF;

    SELECT c.patient_id, c.deleted_at INTO v_patient, v_deleted
      FROM public.conversations c WHERE c.id = NEW.conversation_id;
    IF v_patient IS NULL THEN
        RAISE EXCEPTION 'conversation not found';
    END IF;
    IF v_deleted IS NOT NULL THEN
        RAISE EXCEPTION 'this conversation was deleted' USING ERRCODE = 'HC007';
    END IF;

    IF v_role = 'patient' THEN
        IF v_patient <> v_uid THEN
            RAISE EXCEPTION 'patients may only write to their own conversation';
        END IF;
        NEW.sender_role := 'user';
    ELSIF v_role IN ('staff', 'admin') THEN
        NEW.sender_role := 'team';
    ELSE
        RAISE EXCEPTION 'unsupported role';
    END IF;

    NEW.sender_id := v_uid;
    NEW.user_id := v_patient;
    NEW.created_at := now();
    NEW.content := btrim(NEW.content);
    -- A new message is never born edited or deleted.
    NEW.edited_at := NULL;
    NEW.edit_count := 0;
    NEW.deleted_at := NULL;
    NEW.deleted_by := NULL;
    NEW.deleted_by_role := NULL;
    NEW.purged_at := NULL;
    RETURN NEW;
END;
$$;

-- Edit: the sender, within 15 minutes, at most 10 times.
CREATE OR REPLACE FUNCTION public.chat_edit_message(p_message_id uuid, p_content text)
RETURNS public.chat_messages
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
declare
    v_uid  uuid := auth.uid();
    v_role text := public.chat_caller_role();
    v_text text := btrim(coalesce(p_content, ''));
    v_msg  public.chat_messages := public.chat_lock_message(p_message_id);
begin
    if v_msg.sender_id is distinct from v_uid then
        raise exception 'only the sender can edit a message' using errcode = '42501';
    end if;
    if v_msg.deleted_at is not null then
        raise exception 'message was deleted' using errcode = 'HC002';
    end if;
    if now() - v_msg.created_at > interval '15 minutes' then
        raise exception 'messages can only be edited within 15 minutes' using errcode = 'HC001';
    end if;
    if char_length(v_text) < 1 or char_length(v_text) > 5000 then
        raise exception 'message length' using errcode = '23514';
    end if;
    if v_text = v_msg.content then
        return v_msg;
    end if;
    if v_msg.edit_count >= 10 then
        raise exception 'a message can be edited at most 10 times' using errcode = 'HC006';
    end if;
    insert into public.chat_message_revisions (message_id, conversation_id, action, content, actor_id, actor_role)
    values (v_msg.id, v_msg.conversation_id, 'edit', v_msg.content, v_uid, v_role);
    perform set_config('app.chat_message_write', 'on', true);
    update public.chat_messages m
       set content = v_text, edited_at = now(), edit_count = v_msg.edit_count + 1
     where m.id = v_msg.id
    returning * into v_msg;
    perform set_config('app.chat_message_write', 'off', true);
    return v_msg;
end;
$$;

-- Delete: your own message (a participant: within 5 minutes of sending), or, research team,
-- a participant's message at any time with a reason.
CREATE OR REPLACE FUNCTION public.chat_delete_message(p_message_id uuid, p_reason text DEFAULT NULL::text)
RETURNS public.chat_messages
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
declare
    v_uid    uuid := auth.uid();
    v_role   text := public.chat_caller_role();
    v_msg    public.chat_messages := public.chat_lock_message(p_message_id);
    v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
    v_remove boolean := false;
begin
    if v_msg.deleted_at is not null then
        return v_msg;
    end if;
    if v_msg.sender_id is not distinct from v_uid then
        if v_role = 'patient' and now() - v_msg.created_at > interval '5 minutes' then
            raise exception 'messages can only be deleted within 5 minutes' using errcode = 'HC005';
        end if;
        v_reason := null;
    elsif v_role in ('staff', 'admin') and v_msg.sender_role = 'user' then
        if v_reason is null or char_length(v_reason) > 500 then
            raise exception 'a reason (1-500 characters) is needed to remove a message' using errcode = 'HC004';
        end if;
        v_remove := true;
    else
        raise exception 'you cannot delete this message' using errcode = '42501';
    end if;
    insert into public.chat_message_revisions (message_id, conversation_id, action, content, actor_id, actor_role, reason)
    values (v_msg.id, v_msg.conversation_id, 'delete', v_msg.content, v_uid, v_role, v_reason);
    perform set_config('app.chat_message_write', 'on', true);
    update public.chat_messages m
       set content = '', deleted_at = now(), deleted_by = v_uid,
           deleted_by_role = case when v_role = 'patient' then 'user' else 'team' end
     where m.id = v_msg.id
    returning * into v_msg;
    perform set_config('app.chat_message_write', 'off', true);
    if v_remove then
        insert into public.audit_log (actor_id, actor_role, action, target_type, target_id, subject_user_id, details)
        values (v_uid, v_role, 'chat_message.remove', 'chat_message', v_msg.id, v_msg.user_id,
                jsonb_build_object('reason', v_reason));
    end if;
    return v_msg;
end;
$$;

-- The data assistant must not read titles a participant wrote either.
CREATE OR REPLACE FUNCTION agent_private.column_hidden(p_table name, p_column name, p_type name)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $$
    select p_type in ('vector', 'tsvector', 'bytea')
        or p_column in ('full_name', 'display_id', 'phone', 'text_number', 'address',
                        'content', 'message', 'comment', 'notes', 'summary', 'parts', 'details',
                        'reason', 'last_error', 'embedding_text', 'state')
        or p_column ~* '(email|password|token|secret)'
        or p_column ~* '_key$'
        or (p_table in ('agent_conversations', 'conversations') and p_column = 'title');
$$;
