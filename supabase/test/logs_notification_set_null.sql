
-- ============================================================
-- logs_notifications: preserve audit logs after Auth deletion
-- ============================================================

BEGIN;

DO $$
DECLARE
    v_auth_id uuid := gen_random_uuid();
    v_email text;
    v_user_id integer;
    v_log_id integer;
    v_log_count integer;
    v_log_user_id integer;
BEGIN
    v_email := 'logs-null-' || replace(v_auth_id::text, '-', '') || '@test.local';
    -- Create Auth user. The signup trigger creates public.users.
    INSERT INTO auth.users (id, email)
    VALUES (v_auth_id, v_email);
    SELECT id
    INTO v_user_id
    FROM public.users
    WHERE auth_id = v_auth_id;
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Fixture failed: public.users row was not created';
    END IF;
    -- Create notification audit log.
    INSERT INTO public.logs_notifications (user_id, type, status)
    VALUES (v_user_id, 'test', 'sent')
    RETURNING id INTO v_log_id;
    -- Delete the Auth account.
    DELETE FROM auth.users
    WHERE id = v_auth_id;
    -- Verify public.users was deleted through CASCADE.
    IF EXISTS (
        SELECT 1
        FROM public.users
        WHERE id = v_user_id
    ) THEN
        RAISE EXCEPTION 'Auth deletion did not cascade to public.users';
    END IF;
    -- Verify the notification log still exists.
    SELECT COUNT(*), MAX(user_id)
    INTO v_log_count, v_log_user_id
    FROM public.logs_notifications
    WHERE id = v_log_id;
    IF v_log_count <> 1 THEN
        RAISE EXCEPTION 'Notification log was deleted instead of preserved';
    END IF;
    -- Verify its user reference was nulled.
    IF v_log_user_id IS NOT NULL THEN
        RAISE EXCEPTION 'Notification log user_id was not set to NULL';
    END IF;
END;
$$;

ROLLBACK;

SELECT 'logs-notifications-set-null: passed' AS result;