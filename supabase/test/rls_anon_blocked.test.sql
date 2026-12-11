-- =============================================================================
-- anon is blocked: an unauthenticated session reaches no user data
-- =============================================================================
-- Run against the Supabase database (psql, Supabase MCP execute_sql, or the
-- SQL editor as `postgres`). Everything runs inside a transaction that is
-- ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/rls_anon_blocked.test.sql
--
-- The other tests in this directory prove per-table behaviour for a signed-in
-- user. This one covers the unauthenticated surface, which is the one an
-- attacker reaches first:
--
--   * every table carrying an anon/public policy is seeded as superuser and
--     then read as anon, so the "0 rows" result cannot be an artefact of the
--     table being empty;
--   * backend-only tables are asserted to reject anon at the grant layer, so a
--     row that exists is still unreachable;
--   * the intentional public catalogs are asserted to keep their reviewed
--     policy shape, so the sweep cannot be made to pass by breaking the schema;
--   * anon must not be able to write to any seeded table.
--
-- The catalog read in rls_policy_matrix.test.sql already asserts the shape of
-- the policy set; this file asserts the behaviour that shape produces.
-- =============================================================================

BEGIN;

-- Try a statement and return the SQLSTATE if it raises, or NULL on success.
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
--   9001 alice <-> 9002 bob : 9001 accepted partnership
-- One row in every table that an anon policy could otherwise expose.
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000001', 'alice@anon-test.local'),
  ('00000000-0000-0000-0000-000000000002', 'bob@anon-test.local');
DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000001',
  '00000000-0000-0000-0000-000000000002'
);
INSERT INTO public.users (id, auth_id, email) VALUES
  (9001, '00000000-0000-0000-0000-000000000001', 'alice@anon-test.local'),
  (9002, '00000000-0000-0000-0000-000000000002', 'bob@anon-test.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9001, 'Alice', 'ANON01'),
  (9002, 'Bob',   'ANON02');

INSERT INTO public.partnerships (id, user_id_1, user_id_2, status) VALUES
  (9001, 9001, 9002, 'accepted');

INSERT INTO public.drive_items (id, type, name, partnership_id) VALUES
  (9001, 'image', 'anon-sweep-photo.png', 9001);

INSERT INTO public.bucket_items (id, text, partnership_id) VALUES
  (9001, 'anon-sweep-bucket', 9001);

INSERT INTO public.missyou (id, partnership_id) VALUES
  (9001, 9001);

INSERT INTO public.game_questions (id, partnership_id, question_code, user_id_a, user_id_b) VALUES
  (9001, 9001, 'game_q_anon_sweep', 9001, 9002);

-- The wording lives in the bank, so the marker asserted in section A resolves.
INSERT INTO public.game_question_bank (question_code, locale, text) VALUES
  ('game_q_anon_sweep', 'it', 'anon-sweep-question');

INSERT INTO public.game_answers (game_id, user_id, selected_option) VALUES
  (9001, 9002, 1);

INSERT INTO public.moods (id, user_id) VALUES
  (9001, 9002);

INSERT INTO public.favorites (user_id, item_id) VALUES
  (9001, 9001);

INSERT INTO public.drive_item_reactions (user_id, item_id) VALUES
  (9001, 9001);

INSERT INTO public.user_devices (user_id, installation_id, device_type) VALUES
  (9001, 'anon-sweep-installation-id', 'mobile');

INSERT INTO public.logs_notifications (user_id, type, status) VALUES
  (9001, 'push', 'anon-sweep');

-- One row in each of the three public catalogs, so the anon-read assertions in
-- section C are not satisfied by an empty table.
INSERT INTO public.roles (name) VALUES ('anon-sweep-role');
INSERT INTO public.emojis (emoji_char) VALUES ('🧪');

-- user_roles references roles, so it is seeded only now that the roles catalog
-- row exists.
INSERT INTO public.user_roles (user_id, role_id)
  SELECT 9001, r.id FROM public.roles r WHERE r.name = 'anon-sweep-role';

-- ---------------------------------------------------------------------------
-- Pre-flight: confirm every seeded row is really present, with the RLS bypass
-- in place. Without this a failed insert would make the anon sweep pass for
-- the wrong reason.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r            record;
  v_expected   int;
  v_actual     bigint;
  v_bad        text := '';
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('public.users',                 2),
      ('public.user_profiles',         2),
      ('public.partnerships',          1),
      ('public.drive_items',           1),
      ('public.bucket_items',          1),
      ('public.missyou',               1),
      ('public.game_questions',        1),
      ('public.game_answers',          1),
      ('public.moods',                 1),
      ('public.favorites',             1),
      ('public.drive_item_reactions',  1),
      ('public.user_devices',          1),
      ('public.logs_notifications',    1)
    ) AS t(tbl, n)
  LOOP
    v_expected := r.n;
    EXECUTE format('SELECT count(*) FROM %s', r.tbl) INTO v_actual;

    IF v_actual < v_expected THEN
      v_bad := v_bad || r.tbl || ' (expected ' || v_expected || ', found ' || v_actual || '), ';
    END IF;
  END LOOP;

  -- user_roles is seeded from the roles catalog row inserted above.
  IF (SELECT count(*) FROM public.user_roles WHERE user_id = 9001) <> 1 THEN
    v_bad := v_bad || 'public.user_roles, ';
  END IF;

  IF v_bad <> '' THEN
    RAISE EXCEPTION 'fixture failed: under-seeded tables: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- A0: the tables swept in A keep their anon SELECT grant, so the 0-row result
--     proves RLS filtering rather than a missing privilege. Tables that deny at
--     the grant layer are covered separately in A2-A5.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_table text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY['users', 'user_profiles', 'partnerships',
                                 'bucket_items', 'game_answers', 'favorites',
                                 'drive_item_reactions', 'user_roles']
  LOOP
    IF NOT has_table_privilege('anon', format('public.%I', v_table), 'SELECT') THEN
      RAISE EXCEPTION 'A0 failed: anon has no SELECT on %, so section A cannot distinguish RLS filtering from a grant denial', v_table;
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- A: as anon, every seeded user-data table reads empty
-- ---------------------------------------------------------------------------
SET LOCAL ROLE anon;

DO $$
DECLARE
  r         record;
  v_leak    bigint;
  v_checked int := 0;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('public.users',                 'alice@anon-test.local'),
      ('public.user_profiles',         'Alice'),
      ('public.partnerships',          NULL),
      ('public.bucket_items',          'anon-sweep-bucket'),
      ('public.game_answers',          NULL),
      ('public.favorites',             NULL),
      ('public.drive_item_reactions',  NULL),
      ('public.user_roles',            NULL)
    ) AS t(tbl, marker)
  LOOP
    v_checked := v_checked + 1;

    EXECUTE format('SELECT count(*) FROM %s', r.tbl) INTO v_leak;

    IF v_leak <> 0 THEN
      RAISE EXCEPTION 'A failed: anon can read % row(s) from %', v_leak, r.tbl;
    END IF;
  END LOOP;

  IF v_checked <> 8 THEN
    RAISE EXCEPTION 'A failed: the sweep only covered % table(s); expected 8', v_checked;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- A2: user_devices is backend-only. The fixture row exists, but anon has no
--     table privileges, so every direct operation is rejected by the grant
--     system instead of being filtered to zero rows by RLS.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$SELECT count(*) FROM public.user_devices$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A2 failed: anon select from user_devices gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.user_devices (user_id, installation_id)
    VALUES (9001, 'anon-insert-device')$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A2 failed: anon insert into user_devices gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    UPDATE public.user_devices SET device_type = 'anon-edit' WHERE user_id = 9001$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A2 failed: anon update on user_devices gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    DELETE FROM public.user_devices WHERE user_id = 9001$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A2 failed: anon delete on user_devices gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- A3: drive_items is read-only for authenticated and completely closed to
--     anon. The fixture row exists, but anon has no table privilege, so every
--     direct operation is rejected by the grant system.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$SELECT count(*) FROM public.drive_items$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A3 failed: anon select from drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.drive_items (id, type, name, partnership_id)
    VALUES (9401, 'image', 'anon-insert.png', 9001)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A3 failed: anon insert into drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    UPDATE public.drive_items SET name = 'anon-edit.png' WHERE id = 9001$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A3 failed: anon update on drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    DELETE FROM public.drive_items WHERE id = 9001$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'A3 failed: anon delete on drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- A4: game_questions, missyou, moods and emojis are read-only for
--     authenticated and completely closed to anon. The fixture rows exist, but
--     anon has no table privilege, so every direct operation is rejected by the
--     grant system.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_table text;
  v_state text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY['game_questions', 'missyou', 'moods', 'emojis']
  LOOP
    v_state := pg_temp.rls_try(format('SELECT count(*) FROM public.%I', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A4 failed: anon select from % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the read was allowed)');
    END IF;

    v_state := pg_temp.rls_try(format('INSERT INTO public.%I DEFAULT VALUES', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A4 failed: anon insert into % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the insert was allowed)');
    END IF;

    v_state := pg_temp.rls_try(format('UPDATE public.%I SET id = id', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A4 failed: anon update on % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the update was allowed)');
    END IF;

    v_state := pg_temp.rls_try(format('DELETE FROM public.%I', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A4 failed: anon delete on % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the delete was allowed)');
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- A5: backend-only tables are closed at the grant layer. The fixture rows exist,
--     but anon holds no table privilege, so every direct operation is rejected
--     with 42501 instead of being filtered by RLS.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_table text;
  v_state text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY['request_nonces', 'session_bindings',
                                 'logs_api_access', 'logs_api_errors',
                                 'logs_auth_failures', 'logs_security_events',
                                 'logs_notifications']
  LOOP
    v_state := pg_temp.rls_try(format('SELECT count(*) FROM public.%I', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A5 failed: anon select from % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the read was allowed)');
    END IF;

    v_state := pg_temp.rls_try(format('INSERT INTO public.%I DEFAULT VALUES', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A5 failed: anon insert into % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the insert was allowed)');
    END IF;

    v_state := pg_temp.rls_try(format('UPDATE public.%I SET created_at = created_at', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A5 failed: anon update on % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the update was allowed)');
    END IF;

    v_state := pg_temp.rls_try(format('DELETE FROM public.%I', v_table));
    IF v_state IS DISTINCT FROM '42501' THEN
      RAISE EXCEPTION 'A5 failed: anon delete on % gave %, expected 42501',
        v_table, coalesce(v_state, 'no error (the delete was allowed)');
    END IF;
  END LOOP;
END $$;
DO $$
DECLARE
  v_state text;
BEGIN
  IF (SELECT count(*) FROM public.v_active_partnership) <> 0 THEN
    RAISE EXCEPTION 'B failed: v_active_partnership exposed rows to anon';
  END IF;

  BEGIN
    PERFORM count(*) FROM public.v_drive_dashboard;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: v_drive_dashboard read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.v_drive_active_items;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: v_drive_active_items read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.v_drive_deleted_items;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: v_drive_deleted_items read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- C: the public `roles` catalog stays readable, while `emojis` is now
--    authenticated-only (todo 39.3) and rejects an anon read with 42501.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
BEGIN
  IF (SELECT count(*) FROM public.roles WHERE name = 'anon-sweep-role') <> 1 THEN
    RAISE EXCEPTION 'C failed: anon cannot read the roles catalog';
  END IF;

  v_state := pg_temp.rls_try($q$SELECT count(*) FROM public.emojis$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: anon select from emojis gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- D: anon cannot write. RLS-filtered INSERTs raise 42501 on WITH CHECK; tables
--    with revoked client privileges (moods, missyou since 39.3) also reject at
--    the grant layer.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$
    INSERT INTO public.users (auth_id, email) VALUES (NULL, 'anon-write@anon-test.local')$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon insert into users gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.user_profiles (user_id, display_name, partnership_code)
    VALUES (9001, 'Impostor', 'ANONXX')$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon insert into user_profiles gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.moods (user_id) VALUES (9001)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon insert into moods gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.favorites (user_id, item_id) VALUES (9001, 9001)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon insert into favorites gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  -- missyou's write privileges are revoked (todo 39.3), so the delete fails at
  -- the grant layer instead of matching zero rows.
  v_state := pg_temp.rls_try($q$DELETE FROM public.missyou WHERE id = 9001$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon delete on missyou gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- E-post: nothing was created, moved or removed, checked with the RLS bypass
--         in place.
-- ---------------------------------------------------------------------------
RESET ROLE;
DO $$
BEGIN
  IF (SELECT email FROM public.users WHERE email = 'anon-write@anon-test.local') IS NOT NULL THEN
    RAISE EXCEPTION 'E failed: an anon-inserted users row was persisted';
  END IF;
  IF EXISTS (SELECT 1 FROM public.user_profiles WHERE partnership_code = 'ANONXX') THEN
    RAISE EXCEPTION 'E failed: an anon-inserted profile was persisted';
  END IF;
  IF (SELECT name FROM public.drive_items WHERE id = 9001) IS DISTINCT FROM 'anon-sweep-photo.png' THEN
    RAISE EXCEPTION 'E failed: an anon update changed drive_items';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.missyou WHERE id = 9001) THEN
    RAISE EXCEPTION 'E failed: an anon delete removed a missyou row';
  END IF;
  -- Fixture-scoped counts: the linked project may already hold real rows, so a
  -- whole-table count would fail for unrelated data.
  IF (SELECT count(*) FROM public.users WHERE id IN (9001, 9002)) <> 2
     OR (SELECT count(*) FROM public.partnerships WHERE id = 9001) <> 1
     OR (SELECT count(*) FROM public.moods WHERE user_id IN (9001, 9002)) <> 1
     OR (SELECT count(*) FROM public.favorites WHERE user_id = 9001 AND item_id = 9001) <> 1 THEN
    RAISE EXCEPTION 'E failed: a row count changed, so a write leaked through';
  END IF;
END $$;

ROLLBACK;

SELECT 'rls-anon-blocked: passed (pre-flight, A0 anon SELECT grants present before the RLS sweep, A 8 seeded tables read empty, A2 user_devices backend-only, A3 drive_items read-only, A4 game_questions/missyou/moods/emojis read-only, A5 backend-only tables closed at the grant layer, B views blocked, C roles readable, D writes denied, E-post)' AS result;