-- =============================================================================
-- Notification outbox schema, RLS, atomic claim, lease recovery & retry limits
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
  ('00000000-0000-0000-0000-000000000301', 'alice@outbox-test.local'),
  ('00000000-0000-0000-0000-000000000302', 'bob@outbox-test.local');
DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000301',
  '00000000-0000-0000-0000-000000000302'
);
INSERT INTO public.users (id, auth_id, email) VALUES
  (9301, '00000000-0000-0000-0000-000000000301', 'alice@outbox-test.local'),
  (9302, '00000000-0000-0000-0000-000000000302', 'bob@outbox-test.local');

-- ---------------------------------------------------------------------------
-- 1. Client roles cannot access table or RPC; service_role has full access
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
BEGIN
  IF has_table_privilege('anon', 'public.notification_outbox', 'SELECT, INSERT, UPDATE, DELETE') THEN
    RAISE EXCEPTION '1 failed: anon has privilege on notification_outbox';
  END IF;
  IF has_table_privilege('authenticated', 'public.notification_outbox', 'SELECT, INSERT, UPDATE, DELETE') THEN
    RAISE EXCEPTION '1 failed: authenticated has privilege on notification_outbox';
  END IF;
  IF has_function_privilege('anon', 'public.notification_outbox_claim(text, integer, integer)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: anon can EXECUTE notification_outbox_claim';
  END IF;
  IF has_function_privilege('authenticated', 'public.notification_outbox_claim(text, integer, integer)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: authenticated can EXECUTE notification_outbox_claim';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.notification_outbox_claim(text, integer, integer)', 'EXECUTE') THEN
    RAISE EXCEPTION '1 failed: service_role cannot EXECUTE notification_outbox_claim';
  END IF;
END $$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', json_build_object(
  'sub', '00000000-0000-0000-0000-000000000301',
  'role', 'authenticated'
)::text, true);

DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try('SELECT count(*) FROM public.notification_outbox');
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION '1b failed: authenticated read returned %, expected 42501', coalesce(v_state, 'no error');
  END IF;
END $$;

RESET ROLE;

-- ---------------------------------------------------------------------------
-- 2. Idempotency keys allow multiple NULLs and enforce non-null uniqueness
-- ---------------------------------------------------------------------------
INSERT INTO public.notification_outbox (receiver_id, sender_id, notification_key, idempotency_key)
VALUES
  (9302, 9301, 'missyou', NULL),
  (9302, 9301, 'missyou', NULL),
  (9302, 9301, 'driveItemAdded', 'drive-item:1');

DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$
    INSERT INTO public.notification_outbox (receiver_id, sender_id, notification_key, idempotency_key)
    VALUES (9302, 9301, 'driveItemAdded', 'drive-item:1')$q$);
  IF v_state IS DISTINCT FROM '23505' THEN
    RAISE EXCEPTION '2 failed: duplicate idempotency_key gave %, expected 23505', coalesce(v_state, 'no error');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 3. Atomic claim respects next_attempt_at and recovers expired leases
-- ---------------------------------------------------------------------------
DELETE FROM public.notification_outbox WHERE receiver_id = 9302;

INSERT INTO public.notification_outbox
  (receiver_id, sender_id, notification_key, status, attempts, max_attempts, next_attempt_at, locked_until, locked_by)
VALUES
  -- Due pending job
  (9302, 9301, 'dueJob', 'pending', 0, 5, now() - interval '5 seconds', NULL, NULL),
  -- Future retry job (must NOT be claimed yet)
  (9302, 9301, 'futureJob', 'pending', 1, 5, now() + interval '10 minutes', NULL, NULL),
  -- Crashed in-flight job with remaining attempts -> recovered and claimed
  (9302, 9301, 'expiredRecoverable', 'processing', 1, 5, now() - interval '2 minutes', now() - interval '10 seconds', 'dead-worker'),
  -- Crashed in-flight job at max_attempts -> transitioned to exhausted, NOT claimed again
  (9302, 9301, 'expiredExhausted', 'processing', 5, 5, now() - interval '2 minutes', now() - interval '10 seconds', 'dead-worker');

SET LOCAL ROLE service_role;

DO $$
DECLARE
  v_claimed_keys text[];
  v_exhausted_status text;
  v_future_status text;
BEGIN
  SELECT array_agg(notification_key ORDER BY notification_key)
  INTO v_claimed_keys
  FROM public.notification_outbox_claim('worker-a', 10, 60);

  IF v_claimed_keys IS DISTINCT FROM ARRAY['dueJob', 'expiredRecoverable'] THEN
    RAISE EXCEPTION '3 failed: expected [dueJob, expiredRecoverable], got %', coalesce(v_claimed_keys::text, 'NULL');
  END IF;

  -- A second claim immediately after must get zero jobs (active ones are processing).
  IF EXISTS (SELECT 1 FROM public.notification_outbox_claim('worker-b', 10, 60)) THEN
    RAISE EXCEPTION '3 failed: concurrent second claim returned jobs that are already processing';
  END IF;

  SELECT status INTO v_exhausted_status
  FROM public.notification_outbox
  WHERE receiver_id = 9302 AND notification_key = 'expiredExhausted';

  IF v_exhausted_status IS DISTINCT FROM 'exhausted' THEN
    RAISE EXCEPTION '3 failed: expiredExhausted status is %, expected exhausted', v_exhausted_status;
  END IF;

  SELECT status INTO v_future_status
  FROM public.notification_outbox
  WHERE receiver_id = 9302 AND notification_key = 'futureJob';

  IF v_future_status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION '3 failed: futureJob status is %, expected pending', v_future_status;
  END IF;
END $$;

RESET ROLE;

-- ---------------------------------------------------------------------------
-- 4. updated_at trigger advances when row is updated
-- ---------------------------------------------------------------------------
INSERT INTO public.notification_outbox (receiver_id, sender_id, notification_key, created_at, updated_at)
VALUES (9302, 9301, 'triggerCheck', '2020-01-01T00:00:00Z', '2020-01-01T00:00:00Z');

UPDATE public.notification_outbox
SET status = 'sent', sent_at = now()
WHERE receiver_id = 9302 AND notification_key = 'triggerCheck';

DO $$
DECLARE
  v_updated_at timestamptz;
BEGIN
  SELECT updated_at INTO v_updated_at
  FROM public.notification_outbox
  WHERE receiver_id = 9302 AND notification_key = 'triggerCheck';

  IF v_updated_at IS NULL OR v_updated_at <= '2020-01-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION '4 failed: updated_at trigger did not advance timestamp (got %)', v_updated_at;
  END IF;
END $$;

ROLLBACK;

SELECT 'notification_outbox: passed (1 RLS/grants, 2 idempotency, 3 atomic claim + lease recovery + exhaustion, 4 updated_at trigger)' AS result;
