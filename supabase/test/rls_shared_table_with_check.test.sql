-- =============================================================================
-- Shared tables carry an explicit WITH CHECK
-- (covers audit finding 2.3: FOR ALL policies on partnership-scoped tables)
-- =============================================================================
-- Run against the Supabase database (needs `psql`, Supabase MCP `execute_sql`,
-- or the SQL editor as `postgres`). Everything runs inside a transaction that
-- is ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/rls_shared_table_with_check.test.sql
--
-- Any failed assertion raises an exception and aborts the script.
--
-- The three partnership-scoped tables share the same access shape, so a table
-- that silently dropped out of the sweep would go unnoticed if the leak check
-- only looked at one of them. Every table is therefore probed on its own.
-- bucket_items is the only one still writable by clients; missyou and
-- game_questions are read-only since todo 39.3, and drive_items since 39.2.
-- =============================================================================

BEGIN;

-- Runs a statement and returns the SQLSTATE it raised, or NULL if it
-- succeeded. Used so a rejection can be asserted to be exactly 42501
-- (insufficient_privilege) rather than any error at all.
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

-- ---------------------------------------------------------------------------
-- Fixtures (inserted as superuser, which bypasses RLS)
--   9001 alice <-> 9002 bob    : 9001 accepted partnership
--   9001 alice <-> 9003 carol  : 9002 pending partnership
--   9001 alice <-> 9004 dave   : 9003 cancelled partnership
-- ---------------------------------------------------------------------------
-- auth.users rows satisfy users_auth_id_fkey. The signup trigger provisions a
-- public.users row for each; those are deleted so the explicit fixture ids
-- below do not collide with users_auth_id_key.
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000001', 'alice@rls-test.local'),
  ('00000000-0000-0000-0000-000000000002', 'bob@rls-test.local'),
  ('00000000-0000-0000-0000-000000000003', 'carol@rls-test.local'),
  ('00000000-0000-0000-0000-000000000004', 'dave@rls-test.local');

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000001',
  '00000000-0000-0000-0000-000000000002',
  '00000000-0000-0000-0000-000000000003',
  '00000000-0000-0000-0000-000000000004'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (9001, '00000000-0000-0000-0000-000000000001', 'alice@rls-test.local'),
  (9002, '00000000-0000-0000-0000-000000000002', 'bob@rls-test.local'),
  (9003, '00000000-0000-0000-0000-000000000003', 'carol@rls-test.local'),
  (9004, '00000000-0000-0000-0000-000000000004', 'dave@rls-test.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9001, 'Alice', 'ALICE1'),
  (9002, 'Bob',   'BOB222'),
  (9003, 'Carol', 'CAROL3'),
  (9004, 'Dave',  'DAVE44');

INSERT INTO public.partnerships (id, user_id_1, user_id_2, status, cancel_requested_by, cancel_expires_at) VALUES
  (9001, 9001, 9002, 'accepted',  NULL, NULL),
  (9002, 9001, 9003, 'pending',   NULL, NULL),
  (9003, 9001, 9004, 'cancelled', 9001, now() + interval '7 days');

INSERT INTO public.bucket_items (id, text, partnership_id) VALUES
  (9020, 'accepted-bucket',  9001),
  (9021, 'pending-bucket',   9002),
  (9022, 'cancelled-bucket', 9003);

INSERT INTO public.missyou (id, partnership_id) VALUES
  (9030, 9001),
  (9031, 9002),
  (9032, 9003);

INSERT INTO public.game_questions (id, partnership_id, question_code, user_id_a, user_id_b, status) VALUES
  (9040, 9001, 'game_q_accepted',  9001, 9002, 'both_answered'),
  (9041, 9002, 'game_q_pending',   9001, 9003, 'pending'),
  (9042, 9003, 'game_q_cancelled', 9001, 9004, 'pending');

-- The wording lives in the bank now, so the codes above are seeded there too.
INSERT INTO public.game_question_bank (question_code, locale, text) VALUES
  ('game_q_accepted',      'it', 'accepted-q'),
  ('game_q_pending',       'it', 'pending-q'),
  ('game_q_cancelled',     'it', 'cancelled-q'),
  ('game_q_accepted_new',  'it', 'accepted-new-q');

-- Pre-flight: a fixture that failed to insert would leave every "must be 0"
-- leak assertion satisfied for the wrong reason.
DO $$
BEGIN
  IF (SELECT count(*) FROM public.bucket_items   WHERE id IN (9020, 9021, 9022)) <> 3
     OR (SELECT count(*) FROM public.missyou        WHERE id IN (9030, 9031, 9032)) <> 3
     OR (SELECT count(*) FROM public.game_questions WHERE id IN (9040, 9041, 9042)) <> 3 THEN
    RAISE EXCEPTION 'fixture failed: the shared-row fixtures are incomplete';
  END IF;
  IF (SELECT status FROM public.partnerships WHERE id = 9001) IS DISTINCT FROM 'accepted'
     OR (SELECT status FROM public.partnerships WHERE id = 9002) IS DISTINCT FROM 'pending'
     OR (SELECT status FROM public.partnerships WHERE id = 9003) IS DISTINCT FROM 'cancelled' THEN
    RAISE EXCEPTION 'fixture failed: the partnership statuses are not as intended';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Assertions evaluated as `authenticated` = alice
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000001"}';

-- A. accepted reads work for all three shared tables; bucket_items stays
--    writable for clients, while missyou and game_questions are read-only since
--    39.3.
DO $$
DECLARE
  v_rows int;
  v_state text;
BEGIN
  IF (SELECT count(*) FROM public.bucket_items   WHERE id = 9020) <> 1
     OR (SELECT count(*) FROM public.missyou        WHERE id = 9030) <> 1
     OR (SELECT count(*) FROM public.game_questions WHERE id = 9040) <> 1 THEN
    RAISE EXCEPTION 'A failed: an accepted-partnership row is not readable';
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.bucket_items (id, text, partnership_id)
    VALUES (9111, 'accepted-new-bucket', 9001)$q$);
  IF v_state IS NOT NULL THEN
    RAISE EXCEPTION 'A failed: bucket_items insert into the accepted partnership raised %', v_state;
  END IF;

  IF (SELECT count(*) FROM public.bucket_items WHERE id = 9111) <> 1 THEN
    RAISE EXCEPTION 'A failed: a bucket row inserted into the accepted partnership is not readable back';
  END IF;

  UPDATE public.bucket_items SET done = true WHERE id = 9020;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'A failed: bucket_items update matched % row(s)', v_rows;
  END IF;

  DELETE FROM public.bucket_items WHERE id = 9111;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'A failed: bucket_items delete matched % row(s)', v_rows;
  END IF;
END $$;

-- B. INSERT into a pending partnership must be rejected with 42501 on
--    bucket_items (WITH CHECK) and on the read-only missyou/game_questions
--    tables (no write grant).
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$
    INSERT INTO public.bucket_items (id, text, partnership_id)
    VALUES (9121, 'pending-insert', 9002)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: bucket_items insert into pending partnership gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.missyou (id, partnership_id) VALUES (9122, 9001)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: direct missyou insert gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.game_questions (id, partnership_id, question_code, user_id_a, user_id_b)
    VALUES (9123, 9001, 'game_q_accepted_new', 9001, 9002)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: direct game_questions insert gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;
END $$;

-- C. UPDATE/DELETE on the read-only missyou/game_questions tables must be
--    rejected with 42501 as well.
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$
    UPDATE public.missyou SET created_at = now() WHERE id = 9030$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: missyou update gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    DELETE FROM public.missyou WHERE id = 9030$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: missyou delete gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    UPDATE public.game_questions SET status = 'both_answered' WHERE id = 9040$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: game_questions update gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    DELETE FROM public.game_questions WHERE id = 9040$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: game_questions delete gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;
END $$;

-- D. UPDATE that moves a bucket row out of the accepted partnership must be
--    rejected: the explicit WITH CHECK guards the NEW row.
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$
    UPDATE public.bucket_items SET partnership_id = 9003 WHERE id = 9020$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: bucket_items moved into cancelled partnership gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  IF (SELECT partnership_id FROM public.bucket_items WHERE id = 9020) IS DISTINCT FROM 9001 THEN
    RAISE EXCEPTION 'D failed: the bucket row moved despite the rejection';
  END IF;
END $$;

-- B/C/D-post. Verify no blocked row was persisted, with the RLS bypass in
-- place: alice cannot read the pending/cancelled partnerships, so checking as
-- alice would see nothing and "pass" regardless.
RESET ROLE;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.bucket_items WHERE id IN (9121, 9131))
     OR EXISTS (SELECT 1 FROM public.missyou      WHERE id IN (9122, 9132))
     OR EXISTS (SELECT 1 FROM public.game_questions WHERE id IN (9123, 9133)) THEN
    RAISE EXCEPTION 'B/C failed: a blocked row was persisted';
  END IF;
  IF (SELECT partnership_id FROM public.bucket_items WHERE id = 9021) IS DISTINCT FROM 9002 THEN
    RAISE EXCEPTION 'D failed: a pending-partnership bucket row was modified';
  END IF;
  IF (SELECT partnership_id FROM public.bucket_items WHERE id = 9022) IS DISTINCT FROM 9003 THEN
    RAISE EXCEPTION 'D failed: a cancelled-partnership bucket row was modified';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- anon must be able neither to read nor to write
-- ---------------------------------------------------------------------------
RESET request.jwt.claims;
SET LOCAL ROLE anon;
DO $$
DECLARE
  v_state text;
BEGIN
  IF (SELECT count(*) FROM public.bucket_items)   <> 0 THEN
    RAISE EXCEPTION 'anon failed: bucket_items visible';
  END IF;
  IF (SELECT count(*) FROM public.bucket_items) <> 0 THEN
    RAISE EXCEPTION 'anon failed: bucket_items visible';
  END IF;

  v_state := pg_temp.rls_try($q$SELECT count(*) FROM public.missyou$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: missyou read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$SELECT count(*) FROM public.game_questions$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: game_questions read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.bucket_items (id, text, partnership_id)
    VALUES (9141, 'anon-insert', 9001)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: insert into bucket_items gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- service_role retains full write access (RLS bypass preserved)
-- ---------------------------------------------------------------------------
RESET ROLE;
SET LOCAL ROLE service_role;
DO $$
DECLARE
  v_rows int;
BEGIN
  IF (SELECT count(*) FROM public.bucket_items WHERE id IN (9020, 9021, 9022)) <> 3 THEN
    RAISE EXCEPTION 'I failed: service_role lost bucket_items access';
  END IF;

  INSERT INTO public.bucket_items (id, text, partnership_id) VALUES (9150, 'svc-pending', 9002);
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'I failed: service_role insert into the pending partnership matched % row(s)', v_rows;
  END IF;

  DELETE FROM public.bucket_items WHERE id = 9150;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'I failed: service_role delete matched % row(s)', v_rows;
  END IF;

  UPDATE public.bucket_items SET text = 'svc-edit' WHERE id = 9020;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'I failed: service_role update matched % row(s)', v_rows;
  END IF;
END $$;

ROLLBACK;

SELECT 'shared-table-with-check: passed (pre-flight, A accepted reads + bucket writes, B direct inserts denied, C direct updates/deletes denied, D cross-partnership bucket move, B/C/D-post leak checks, anon, I service_role)' AS result;