-- =============================================================================
-- Shared notification outbox enqueue RPC: grants, persistence, idempotency
-- =============================================================================
-- Everything runs inside a transaction that is ROLLED BACK.

BEGIN;

INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000501', 'alice@outbox-enqueue-test.local'),
  ('00000000-0000-0000-0000-000000000502', 'bob@outbox-enqueue-test.local');
DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000501',
  '00000000-0000-0000-0000-000000000502'
);
INSERT INTO public.users (id, auth_id, email) VALUES
  (9501, '00000000-0000-0000-0000-000000000501', 'alice@outbox-enqueue-test.local'),
  (9502, '00000000-0000-0000-0000-000000000502', 'bob@outbox-enqueue-test.local');

-- ---------------------------------------------------------------------------
-- 1. Function grants: backend-only (service_role / postgres)
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF has_function_privilege('anon', 'public.notification_outbox_enqueue(integer, integer, text, text, jsonb, text, integer, timestamp with time zone)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: anon can EXECUTE notification_outbox_enqueue';
  END IF;
  IF has_function_privilege('authenticated', 'public.notification_outbox_enqueue(integer, integer, text, text, jsonb, text, integer, timestamp with time zone)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: authenticated can EXECUTE notification_outbox_enqueue';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.notification_outbox_enqueue(integer, integer, text, text, jsonb, text, integer, timestamp with time zone)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: service_role cannot EXECUTE notification_outbox_enqueue';
  END IF;
END $$;

SET LOCAL ROLE service_role;

-- ---------------------------------------------------------------------------
-- 2. Persists a pending job with table defaults when only the key is supplied
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_res jsonb;
  v_row public.notification_outbox%ROWTYPE;
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'missyou'
  ) INTO v_res;

  IF (v_res ->> 'deduplicated')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION '2 failed: first enqueue reported deduplicated';
  END IF;

  v_row := jsonb_populate_record(NULL::public.notification_outbox, v_res -> 'job');
  IF v_row.id IS NULL
     OR v_row.status <> 'pending'
     OR v_row.attempts <> 0
     OR v_row.max_attempts <> 5
     OR v_row.type <> 'partner'
     OR v_row.payload <> '{}'::jsonb
     OR v_row.idempotency_key IS NOT NULL THEN
    RAISE EXCEPTION '2 failed: unexpected persisted job %', v_res -> 'job';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 3. NULL idempotency keys stay distinct (miss-you taps are separate jobs)
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_first jsonb;
  v_second jsonb;
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'missyou'
  ) INTO v_first;

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'missyou'
  ) INTO v_second;

  IF (v_first -> 'job' ->> 'id') = (v_second -> 'job' ->> 'id') THEN
    RAISE EXCEPTION '3 failed: NULL idempotency keys reused a job id';
  END IF;
  IF (v_second ->> 'deduplicated')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION '3 failed: NULL idempotency key was deduplicated';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 4. Same idempotency key deduplicates and returns the original job
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_first jsonb;
  v_second jsonb;
  v_job_count integer;
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'driveItemAdded',
    p_payload => '{"driveItemId":1}'::jsonb,
    p_idempotency_key => 'drive_item_added:1'
  ) INTO v_first;

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'driveItemAdded',
    p_payload => '{"driveItemId":1}'::jsonb,
    p_idempotency_key => 'drive_item_added:1'
  ) INTO v_second;

  IF (v_first ->> 'deduplicated')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION '4 failed: first keyed enqueue reported deduplicated';
  END IF;
  IF (v_second ->> 'deduplicated')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '4 failed: duplicate key was not deduplicated';
  END IF;
  IF (v_first -> 'job' ->> 'id') <> (v_second -> 'job' ->> 'id') THEN
    RAISE EXCEPTION '4 failed: duplicate key returned a different job';
  END IF;

  SELECT count(*) INTO v_job_count
  FROM public.notification_outbox
  WHERE idempotency_key = 'drive_item_added:1';
  IF v_job_count <> 1 THEN
    RAISE EXCEPTION '4 failed: expected 1 row for the key, found %', v_job_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 5. Explicit max_attempts and next_attempt_at are persisted
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_res jsonb;
  v_row public.notification_outbox%ROWTYPE;
  v_next timestamptz := now() + interval '10 minutes';
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'moodUpdated',
    p_payload => '{"emojiChar":"heart"}'::jsonb,
    p_max_attempts => 2,
    p_next_attempt_at => v_next
  ) INTO v_res;

  v_row := jsonb_populate_record(NULL::public.notification_outbox, v_res -> 'job');
  IF v_row.max_attempts <> 2
     OR v_row.next_attempt_at <> v_next
     OR v_row.payload ->> 'emojiChar' <> 'heart' THEN
    RAISE EXCEPTION '5 failed: explicit options not persisted: %', v_res -> 'job';
  END IF;
END $$;

RESET ROLE;

ROLLBACK;

SELECT 'notification_outbox_enqueue: passed (1 grants, 2 defaults, 3 NULL-key jobs, 4 key idempotency, 5 explicit options)' AS result;
