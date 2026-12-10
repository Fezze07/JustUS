-- =============================================================================
-- Shared notification outbox enqueue RPC: grants, persistence, idempotency
-- =============================================================================
-- Everything runs inside a transaction that is ROLLED BACK.

BEGIN;

INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000501', 'alice@outbox-enqueue-test.local'),
  ('00000000-0000-0000-0000-000000000502', 'bob@outbox-enqueue-test.local'),
  ('00000000-0000-0000-0000-000000000503', 'carol@outbox-enqueue-test.local');
DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000501',
  '00000000-0000-0000-0000-000000000502',
  '00000000-0000-0000-0000-000000000503'
);
INSERT INTO public.users (id, auth_id, email) VALUES
  (9501, '00000000-0000-0000-0000-000000000501', 'alice@outbox-enqueue-test.local'),
  (9502, '00000000-0000-0000-0000-000000000502', 'bob@outbox-enqueue-test.local'),
  (9503, '00000000-0000-0000-0000-000000000503', 'carol@outbox-enqueue-test.local');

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

-- ---------------------------------------------------------------------------
-- 6. answerReminder cooldown: first accepted, second rejected with available_at
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_first jsonb;
  v_second jsonb;
  v_row public.notification_outbox%ROWTYPE;
  v_expected timestamptz;
  v_count integer;
BEGIN
  DELETE FROM public.notification_outbox
  WHERE sender_id = 9501 AND notification_key = 'answerReminder';

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder',
    p_payload => '{"questionId":1}'::jsonb
  ) INTO v_first;

  IF (v_first ->> 'cooldown')::boolean IS TRUE THEN
    RAISE EXCEPTION '6 failed: the first reminder was put on cooldown';
  END IF;
  IF jsonb_typeof(v_first -> 'job') IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION '6 failed: the first reminder did not return a job: %', v_first;
  END IF;

  v_row := jsonb_populate_record(NULL::public.notification_outbox, v_first -> 'job');
  v_expected := v_row.created_at + interval '30 minutes';
  IF (v_first ->> 'available_at')::timestamptz IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION '6 failed: available_at % is not created_at + 30m (%)',
      v_first ->> 'available_at', v_expected;
  END IF;

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder',
    p_payload => '{"questionId":2}'::jsonb
  ) INTO v_second;

  IF (v_second ->> 'cooldown')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '6 failed: the second reminder was not put on cooldown: %', v_second;
  END IF;
  IF jsonb_typeof(v_second -> 'job') IS DISTINCT FROM 'null' THEN
    RAISE EXCEPTION '6 failed: the cooldown result returned a job: %', v_second;
  END IF;
  IF (v_second ->> 'available_at')::timestamptz IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION '6 failed: the cooldown available_at differs from the first one';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notification_outbox
  WHERE sender_id = 9501 AND notification_key = 'answerReminder';
  IF v_count <> 1 THEN
    RAISE EXCEPTION '6 failed: expected 1 reminder row, found %', v_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 7. Idempotency is resolved before the cooldown
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_first jsonb;
  v_second jsonb;
  v_count integer;
BEGIN
  DELETE FROM public.notification_outbox
  WHERE sender_id = 9501 AND notification_key = 'answerReminder';

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder',
    p_idempotency_key => 'reminder:1'
  ) INTO v_first;

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9503,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder',
    p_idempotency_key => 'reminder:1'
  ) INTO v_second;

  IF (v_second ->> 'deduplicated')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '7 failed: a repeated key inside the cooldown was not deduplicated';
  END IF;
  IF (v_first -> 'job' ->> 'id') IS DISTINCT FROM (v_second -> 'job' ->> 'id') THEN
    RAISE EXCEPTION '7 failed: the repeated key returned a different job';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notification_outbox
  WHERE sender_id = 9501 AND notification_key = 'answerReminder';
  IF v_count <> 1 THEN
    RAISE EXCEPTION '7 failed: expected 1 reminder row after deduplication, found %', v_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 8. Different senders keep independent cooldowns
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_res jsonb;
  v_count integer;
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9501,
    p_sender_id => 9502,
    p_notification_key => 'answerReminder'
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS TRUE THEN
    RAISE EXCEPTION '8 failed: the second sender inherited the first sender cooldown';
  END IF;

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9501,
    p_sender_id => 9502,
    p_notification_key => 'answerReminder'
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '8 failed: the second sender did not get its own cooldown';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notification_outbox
  WHERE sender_id = 9502 AND notification_key = 'answerReminder';
  IF v_count <> 1 THEN
    RAISE EXCEPTION '8 failed: expected 1 row for the second sender, found %', v_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 9. Recipient and question do not narrow the sender cooldown
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_res jsonb;
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9503,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder',
    p_payload => '{"questionId":99}'::jsonb
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '9 failed: a different recipient bypassed the cooldown';
  END IF;

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder',
    p_payload => '{"questionId":77}'::jsonb
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '9 failed: a different question bypassed the cooldown';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 10. Every delivery state counts toward the cooldown
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
  v_res jsonb;
BEGIN
  FOREACH v_state IN ARRAY ARRAY['pending', 'processing', 'sent', 'exhausted'] LOOP
    DELETE FROM public.notification_outbox
    WHERE sender_id = 9501 AND notification_key = 'answerReminder';

    INSERT INTO public.notification_outbox (
      receiver_id, sender_id, notification_key, status, created_at
    ) VALUES (
      9502, 9501, 'answerReminder', v_state, clock_timestamp() - interval '5 minutes'
    );

    SELECT public.notification_outbox_enqueue(
      p_receiver_id => 9503,
      p_sender_id => 9501,
      p_notification_key => 'answerReminder'
    ) INTO v_res;

    IF (v_res ->> 'cooldown')::boolean IS NOT TRUE THEN
      RAISE EXCEPTION '10 failed: a % reminder did not count toward the cooldown', v_state;
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 11. Exact 30-minute boundary: inside is blocked, at/after is accepted
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_res jsonb;
  v_now timestamptz;
BEGIN
  DELETE FROM public.notification_outbox
  WHERE sender_id = 9501 AND notification_key = 'answerReminder';

  INSERT INTO public.notification_outbox (
    receiver_id, sender_id, notification_key, created_at
  ) VALUES (
    9502, 9501, 'answerReminder', clock_timestamp() - interval '29 minutes 59 seconds'
  );

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder'
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '11 failed: a 29m59s reminder did not block the cooldown';
  END IF;

  DELETE FROM public.notification_outbox
  WHERE sender_id = 9501 AND notification_key = 'answerReminder';

  v_now := clock_timestamp();
  INSERT INTO public.notification_outbox (
    receiver_id, sender_id, notification_key, created_at
  ) VALUES (
    9502, 9501, 'answerReminder', v_now - interval '30 minutes'
  );

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'answerReminder'
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS TRUE THEN
    RAISE EXCEPTION '11 failed: a 30-minute-old reminder still blocked the cooldown';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 12. answerReminder requires a sender; other keys ignore the cooldown
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
  v_res jsonb;
BEGIN
  BEGIN
    PERFORM public.notification_outbox_enqueue(
      p_receiver_id => 9502,
      p_sender_id => NULL,
      p_notification_key => 'answerReminder'
    );
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;

  IF v_state IS DISTINCT FROM 'P0001' THEN
    RAISE EXCEPTION '12 failed: a NULL sender gave %, expected P0001', coalesce(v_state, 'no error');
  END IF;

  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9502,
    p_sender_id => 9501,
    p_notification_key => 'missyou'
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS TRUE THEN
    RAISE EXCEPTION '12 failed: a non-reminder key was put on the reminder cooldown';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 13. The answerReminder partial index exists
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_indexes
    WHERE schemaname = 'public'
      AND indexname = 'idx_notification_outbox_answer_reminder'
      AND indexdef LIKE '%answerReminder%'
  ) THEN
    RAISE EXCEPTION '13 failed: idx_notification_outbox_answer_reminder is missing';
  END IF;
END $$;

RESET ROLE;

ROLLBACK;

SELECT 'notification_outbox_enqueue: passed (1 grants, 2 defaults, 3 NULL-key jobs, 4 key idempotency, 5 explicit options, 6 reminder cooldown, 7 idempotency before cooldown, 8 sender isolation, 9 recipient/question independence, 10 delivery states, 11 30-minute boundary, 12 sender required, 13 partial index)' AS result;
