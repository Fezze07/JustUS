-- =============================================================================
-- Drive and favorites change probes with soft-deleted rows (todo 41.6)
-- =============================================================================
-- Run against the Supabase database (psql, Supabase MCP execute_sql, or the
-- SQL editor as `postgres`). Everything runs inside a transaction that is
-- ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/drive_change_probes.test.sql
--
-- `drive_change_probe()` must keep tombstones in `max_updated_at` (otherwise an
-- offline deletion is never revalidated) but count only active items, matching
-- `v_drive_active_items`. `favorites_change_probe()` keeps every favorite's
-- `created_at` in the timestamp but counts only favorites on active items.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- Fixtures (inserted as superuser, which bypasses RLS)
--   partnership 9201 (accepted): alice 9201 <-> bob 9202
--     drive_items: 9201 active, 9202 tombstone, 9203 active
--   partnership 9202 (accepted): carol 9203 <-> dave 9204
--     drive_items: 9301 tombstone only (zero active rows)
--   favorites: alice -> 9201 (active) and 9202 (tombstone);
--              bob -> 9203 (active); carol -> 9301 (tombstone)
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000201', 'alice@probe-test.local'),
  ('00000000-0000-0000-0000-000000000202', 'bob@probe-test.local'),
  ('00000000-0000-0000-0000-000000000203', 'carol@probe-test.local'),
  ('00000000-0000-0000-0000-000000000204', 'dave@probe-test.local');

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000201',
  '00000000-0000-0000-0000-000000000202',
  '00000000-0000-0000-0000-000000000203',
  '00000000-0000-0000-0000-000000000204'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (9201, '00000000-0000-0000-0000-000000000201', 'alice@probe-test.local'),
  (9202, '00000000-0000-0000-0000-000000000202', 'bob@probe-test.local'),
  (9203, '00000000-0000-0000-0000-000000000203', 'carol@probe-test.local'),
  (9204, '00000000-0000-0000-0000-000000000204', 'dave@probe-test.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9201, 'Alice', 'PRB4AA'),
  (9202, 'Bob',   'PRB4BB'),
  (9203, 'Carol', 'PRB4CC'),
  (9204, 'Dave',  'PRB4DD');

INSERT INTO public.partnerships (id, user_id_1, user_id_2, status) VALUES
  (9201, 9201, 9202, 'accepted'),
  (9202, 9203, 9204, 'accepted');

INSERT INTO public.drive_items
  (id, type, name, partnership_id, created_at, updated_at, deleted_at) VALUES
  (9201, 'image', 'probe-active-alice.png', 9201,
   '2020-01-01T00:00:00Z'::timestamptz, '2020-01-01T00:00:00Z'::timestamptz, NULL),
  (9202, 'image', 'probe-deleted-alice.png', 9201,
   '2020-01-01T00:00:00Z'::timestamptz, '2021-05-01T00:00:00Z'::timestamptz,
   '2021-05-01T00:00:00Z'::timestamptz),
  (9203, 'image', 'probe-active-bob.png', 9201,
   '2020-01-01T00:00:00Z'::timestamptz, '2020-01-01T00:00:00Z'::timestamptz, NULL),
  (9301, 'image', 'probe-deleted-carol.png', 9202,
   '2020-01-01T00:00:00Z'::timestamptz, '2021-06-01T00:00:00Z'::timestamptz,
   '2021-06-01T00:00:00Z'::timestamptz);

INSERT INTO public.favorites (user_id, item_id, created_at) VALUES
  (9201, 9201, '2020-02-01T00:00:00Z'::timestamptz),
  (9201, 9202, '2022-01-01T00:00:00Z'::timestamptz),
  (9202, 9203, '2020-03-01T00:00:00Z'::timestamptz),
  (9203, 9301, '2022-02-01T00:00:00Z'::timestamptz);

-- ---------------------------------------------------------------------------
-- A: both functions keep their signature, volatility, invoker and grants.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_prosecdef  boolean;
  v_provolatile "char";
  v_proconfig  text[];
BEGIN
  IF to_regprocedure('public.drive_change_probe()') IS NULL THEN
    RAISE EXCEPTION 'A failed: public.drive_change_probe() is missing';
  END IF;
  IF to_regprocedure('public.favorites_change_probe()') IS NULL THEN
    RAISE EXCEPTION 'A failed: public.favorites_change_probe() is missing';
  END IF;

  SELECT p.prosecdef, p.provolatile, p.proconfig
    INTO v_prosecdef, v_provolatile, v_proconfig
  FROM pg_proc p
  WHERE p.oid = 'public.drive_change_probe()'::regprocedure;
  IF v_prosecdef THEN
    RAISE EXCEPTION 'A failed: drive_change_probe is SECURITY DEFINER';
  END IF;
  IF v_provolatile <> 's' THEN
    RAISE EXCEPTION 'A failed: drive_change_probe volatility is %', v_provolatile;
  END IF;
  IF NOT ('search_path=public' = ANY (v_proconfig)) THEN
    RAISE EXCEPTION 'A failed: drive_change_probe search_path is %', v_proconfig;
  END IF;

  SELECT p.prosecdef, p.provolatile, p.proconfig
    INTO v_prosecdef, v_provolatile, v_proconfig
  FROM pg_proc p
  WHERE p.oid = 'public.favorites_change_probe()'::regprocedure;
  IF v_prosecdef THEN
    RAISE EXCEPTION 'A failed: favorites_change_probe is SECURITY DEFINER';
  END IF;
  IF v_provolatile <> 's' THEN
    RAISE EXCEPTION 'A failed: favorites_change_probe volatility is %', v_provolatile;
  END IF;
  IF NOT ('search_path=public' = ANY (v_proconfig)) THEN
    RAISE EXCEPTION 'A failed: favorites_change_probe search_path is %', v_proconfig;
  END IF;

  IF has_function_privilege('anon', 'public.drive_change_probe()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.favorites_change_probe()', 'EXECUTE') THEN
    RAISE EXCEPTION 'A failed: anon can execute a change probe';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.drive_change_probe()', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.favorites_change_probe()', 'EXECUTE') THEN
    RAISE EXCEPTION 'A failed: authenticated cannot execute a change probe';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.drive_change_probe()', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.favorites_change_probe()', 'EXECUTE') THEN
    RAISE EXCEPTION 'A failed: service_role cannot execute a change probe';
  END IF;

  IF (SELECT count(*) FROM public.drive_change_probe()) <> 1
     OR (SELECT count(*) FROM public.favorites_change_probe()) <> 1 THEN
    RAISE EXCEPTION 'A failed: a change probe did not return exactly one row';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- B: alice's drive probe counts only the two active items but keeps the
--    tombstone's newer updated_at as the cursor.
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000201"}';

DO $$
DECLARE
  v_max   timestamptz;
  v_count bigint;
BEGIN
  SELECT p.max_updated_at, p.item_count INTO v_max, v_count
  FROM public.drive_change_probe() p;

  IF v_max IS DISTINCT FROM '2021-05-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'B failed: drive max_updated_at is %, expected the tombstone timestamp', v_max;
  END IF;
  IF v_count <> 2 THEN
    RAISE EXCEPTION 'B failed: drive item_count is %, expected 2 active items', v_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- C: alice's favorites probe ignores the favorite on the tombstone: only the
--    active favorite contributes the timestamp and the count; bob's favorite
--    is not visible.
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000201"}';

DO $$
DECLARE
  v_max   timestamptz;
  v_count bigint;
BEGIN
  SELECT p.max_updated_at, p.item_count INTO v_max, v_count
  FROM public.favorites_change_probe() p;

  IF v_max IS DISTINCT FROM '2020-02-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'C failed: favorites max_updated_at is %, expected the active favorite timestamp', v_max;
  END IF;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'C failed: favorites item_count is %, expected 1 active favorite', v_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- D: bob sees the same partnership totals as alice but only his own favorite.
-- ---------------------------------------------------------------------------
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000202"}';

DO $$
DECLARE
  v_max     timestamptz;
  v_count   bigint;
  v_fav_max timestamptz;
  v_fav_count bigint;
BEGIN
  SELECT p.max_updated_at, p.item_count INTO v_max, v_count
  FROM public.drive_change_probe() p;
  IF v_max IS DISTINCT FROM '2021-05-01T00:00:00Z'::timestamptz OR v_count <> 2 THEN
    RAISE EXCEPTION 'D failed: bob drive probe is (%, %), expected tombstone timestamp and 2', v_max, v_count;
  END IF;

  SELECT p.max_updated_at, p.item_count INTO v_fav_max, v_fav_count
  FROM public.favorites_change_probe() p;
  IF v_fav_max IS DISTINCT FROM '2020-03-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'D failed: bob favorites max_updated_at is %', v_fav_max;
  END IF;
  IF v_fav_count <> 1 THEN
    RAISE EXCEPTION 'D failed: bob favorites item_count is %', v_fav_count;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- E: a partnership whose only items are tombstones reports zero active rows
--    while still exposing the tombstone timestamp; dave has no favorites.
-- ---------------------------------------------------------------------------
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000203"}';

DO $$
DECLARE
  v_max       timestamptz;
  v_count     bigint;
  v_fav_max   timestamptz;
  v_fav_count bigint;
BEGIN
  SELECT p.max_updated_at, p.item_count INTO v_max, v_count
  FROM public.drive_change_probe() p;
  IF v_max IS DISTINCT FROM '2021-06-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'E failed: carol drive max_updated_at is %', v_max;
  END IF;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'E failed: carol drive item_count is %, expected 0', v_count;
  END IF;

  SELECT p.max_updated_at, p.item_count INTO v_fav_max, v_fav_count
  FROM public.favorites_change_probe() p;
  IF v_fav_max IS NOT NULL THEN
    RAISE EXCEPTION 'E failed: carol favorites max_updated_at is %, expected NULL for a tombstone-only favorite', v_fav_max;
  END IF;
  IF v_fav_count <> 0 THEN
    RAISE EXCEPTION 'E failed: carol favorites item_count is %, expected 0', v_fav_count;
  END IF;
END $$;

SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000204"}';

DO $$
DECLARE
  v_fav_max   timestamptz;
  v_fav_count bigint;
BEGIN
  SELECT p.max_updated_at, p.item_count INTO v_fav_max, v_fav_count
  FROM public.favorites_change_probe() p;
  IF v_fav_max IS NOT NULL THEN
    RAISE EXCEPTION 'E failed: dave favorites max_updated_at is %', v_fav_max;
  END IF;
  IF v_fav_count <> 0 THEN
    RAISE EXCEPTION 'E failed: dave favorites item_count is %', v_fav_count;
  END IF;
END $$;

ROLLBACK;

SELECT 'drive-change-probes: passed (A signature/security/grants, B drive timestamp keeps tombstone + count active-only, C favorites timestamp and count active-only, D caller favorite isolation, E zero-count partnerships)' AS result;
