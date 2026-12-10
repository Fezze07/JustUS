-- =============================================================================
-- Atomic Drive upload completion + notification outbox enqueue RPC
-- =============================================================================
-- Everything runs inside a transaction that is ROLLED BACK.

BEGIN;

CREATE FUNCTION pg_temp.rls_try(p_sql text)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
  v_state text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  RETURN v_state;
END $$;

GRANT EXECUTE ON FUNCTION pg_temp.rls_try(text) TO PUBLIC;

INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000401', 'alice@drive-complete-test.local'),
  ('00000000-0000-0000-0000-000000000402', 'bob@drive-complete-test.local'),
  ('00000000-0000-0000-0000-000000000403', 'charlie@drive-complete-test.local');
DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000401',
  '00000000-0000-0000-0000-000000000402',
  '00000000-0000-0000-0000-000000000403'
);
INSERT INTO public.users (id, auth_id, email) VALUES
  (9401, '00000000-0000-0000-0000-000000000401', 'alice@drive-complete-test.local'),
  (9402, '00000000-0000-0000-0000-000000000402', 'bob@drive-complete-test.local'),
  (9403, '00000000-0000-0000-0000-000000000403', 'charlie@drive-complete-test.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9401, 'Alice', 'DC9401'),
  (9402, 'Bob', 'DC9402'),
  (9403, 'Charlie', 'DC9403');

INSERT INTO public.partnerships (id, user_id_1, user_id_2, status) VALUES
  (9401, 9401, 9402, 'accepted');

-- ---------------------------------------------------------------------------
-- 1. Function grants: backend-only (service_role / postgres)
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF has_function_privilege('anon', 'public.media_complete_drive_upload(integer, integer, text, text, text, text, bigint, jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: anon can EXECUTE media_complete_drive_upload';
  END IF;
  IF has_function_privilege('authenticated', 'public.media_complete_drive_upload(integer, integer, text, text, text, text, bigint, jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: authenticated can EXECUTE media_complete_drive_upload';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.media_complete_drive_upload(integer, integer, text, text, text, text, bigint, jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: service_role cannot EXECUTE media_complete_drive_upload';
  END IF;
END $$;

SET LOCAL ROLE service_role;

-- ---------------------------------------------------------------------------
-- 2. Completes upload, creates 1 outbox job for trusted partner, deduplicates retries
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_res1 jsonb;
  v_res2 jsonb;
  v_item_id integer;
  v_job_count integer;
  v_outbox_row public.notification_outbox%ROWTYPE;
BEGIN
  SELECT public.media_complete_drive_upload(
    9401,
    9401,
    'image',
    'uploads/9401/memory-1.jpg',
    'memory.jpg',
    'image/jpeg',
    4096,
    '{"source":"backend-signed-url","partner_id":9403,"partnerName":"Spoofed","uploadId":"upload-abc"}'::jsonb
  ) INTO v_res1;

  v_item_id := (v_res1 -> 'item' ->> 'id')::integer;
  IF (v_res1 ->> 'notification_enqueued')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '2 failed: expected notification_enqueued=true on first completion';
  END IF;

  SELECT count(*) INTO v_job_count
  FROM public.notification_outbox
  WHERE idempotency_key = 'drive_item_added:' || v_item_id::text;

  IF v_job_count <> 1 THEN
    RAISE EXCEPTION '2 failed: expected 1 outbox job, found %', v_job_count;
  END IF;

  SELECT * INTO v_outbox_row
  FROM public.notification_outbox
  WHERE idempotency_key = 'drive_item_added:' || v_item_id::text;

  IF v_outbox_row.receiver_id <> 9402
     OR v_outbox_row.sender_id <> 9401
     OR v_outbox_row.notification_key <> 'driveItemAdded'
     OR (v_outbox_row.payload -> 'params' ->> 'partnerName') <> 'Alice'
     OR (v_outbox_row.payload ->> 'uploadId') <> 'upload-abc' THEN
    RAISE EXCEPTION '2 failed: untrusted or incorrect outbox fields: %', row_to_json(v_outbox_row);
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.drive_items
    WHERE name = 'uploads/9401/memory-1.jpg'
      AND metadata ? 'uploadId'
  ) THEN
    RAISE EXCEPTION '2 failed: uploadId leaked into stored drive_items.metadata';
  END IF;

  -- Simulate the first job already completed before the retry arrives.
  UPDATE public.notification_outbox
  SET status = 'sent', sent_at = now()
  WHERE id = v_outbox_row.id;

  SELECT public.media_complete_drive_upload(
    9401,
    9401,
    'image',
    'uploads/9401/memory-1.jpg',
    'memory.jpg',
    'image/jpeg',
    4096,
    '{"source":"backend-signed-url"}'::jsonb
  ) INTO v_res2;

  IF (v_res2 -> 'item' ->> 'id')::integer <> v_item_id THEN
    RAISE EXCEPTION '2 failed: retry changed item id';
  END IF;
  IF (v_res2 ->> 'notification_enqueued')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION '2 failed: retry must not enqueue duplicate notification';
  END IF;

  SELECT count(*) INTO v_job_count
  FROM public.notification_outbox
  WHERE idempotency_key = 'drive_item_added:' || v_item_id::text;

  IF v_job_count <> 1 THEN
    RAISE EXCEPTION '2 failed: retry created duplicate outbox rows (%)', v_job_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 3. Rejects non-member actor and invalid key prefix
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$
    SELECT public.media_complete_drive_upload(
      9403, 9401, 'image', 'uploads/9401/intruder.jpg', 'intruder.jpg', 'image/jpeg', 1024, '{}'::jsonb
    )$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION '3 failed: non-member gave %, expected 42501', coalesce(v_state, 'no error');
  END IF;

  v_state := pg_temp.rls_try($q$
    SELECT public.media_complete_drive_upload(
      9401, 9401, 'image', 'profile/9401/avatar.jpg', 'avatar.jpg', 'image/jpeg', 1024, '{}'::jsonb
    )$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION '3 failed: wrong prefix gave %, expected 42501', coalesce(v_state, 'no error');
  END IF;
END $$;

RESET ROLE;

-- ---------------------------------------------------------------------------
-- 4. Atomicity: outbox insert failure rolls back the drive_items insert
-- ---------------------------------------------------------------------------
CREATE FUNCTION pg_temp.abort_outbox_insert()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'simulated outbox failure';
END $$;

CREATE TRIGGER test_abort_outbox
  BEFORE INSERT ON public.notification_outbox
  FOR EACH ROW
  EXECUTE FUNCTION pg_temp.abort_outbox_insert();

SET LOCAL ROLE service_role;

DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$
    SELECT public.media_complete_drive_upload(
      9401, 9401, 'image', 'uploads/9401/atomic-fail.jpg', 'atomic.jpg', 'image/jpeg', 2048, '{}'::jsonb
    )$q$);
  IF v_state IS DISTINCT FROM 'P0001' THEN
    RAISE EXCEPTION '4 failed: expected simulated failure P0001, got %', coalesce(v_state, 'no error');
  END IF;

  IF EXISTS (SELECT 1 FROM public.drive_items WHERE name = 'uploads/9401/atomic-fail.jpg') THEN
    RAISE EXCEPTION '4 failed: drive_items row persisted despite outbox failure';
  END IF;
END $$;

ROLLBACK;

SELECT 'media_complete_drive_upload: passed (1 grants, 2 atomic enqueue + trusted params + retry idempotency, 3 membership/prefix guards, 4 rollback atomicity)' AS result;
