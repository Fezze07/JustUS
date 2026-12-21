-- =============================================================================
-- Onboarding schema, RPCs, permissions and rollback (todo.md 45.9)
-- =============================================================================
-- Run against the Supabase database (psql, Supabase MCP execute_sql, or the
-- SQL editor as `postgres`). Everything runs inside a transaction that is
-- ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/onboarding_complete.test.sql
--
-- Covers:
--   * nullable onboarding columns and their NULL defaults;
--   * profile_update_display_name and atomic profile_complete_onboarding
--     (COALESCE preserves an existing personal timestamp);
--   * partnership_update_couple_emojis and partnership_update_anniversary_date;
--   * partnership_complete_onboarding reusing both internal RPCs and keeping
--     each member's individual onboarding timestamp isolated and preserved;
--   * updated v_active_partnership fields and member scoping;
--   * rejection of unresolved callers, strangers, pending/cancelled members,
--     accepted non-members and anon;
--   * full rollback when an internal update fails;
--   * restored, deleted and new partnership timestamp behaviour;
--   * direct client writes to the onboarding timestamps denied at the
--     column-privilege layer while privileged roles keep access.
-- =============================================================================

BEGIN;

-- Helpers available to every role below.
CREATE FUNCTION pg_temp.onb_expect_fail(
  p_sql text,
  p_state text,
  p_prefix text,
  p_label text
)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_state text;
  v_msg text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
    v_msg := SQLERRM;
  END;
  IF v_state IS NULL THEN
    RAISE EXCEPTION '% failed: statement succeeded (expected % %)', p_label, p_state, p_prefix;
  END IF;
  IF v_state <> p_state OR (p_prefix IS NOT NULL AND v_msg NOT LIKE p_prefix || '%') THEN
    RAISE EXCEPTION '% failed: got % / %, expected % / %', p_label, v_state, v_msg, p_state, p_prefix;
  END IF;
END $$;

GRANT EXECUTE ON FUNCTION pg_temp.onb_expect_fail(text, text, text, text) TO PUBLIC;

-- Shared trigger function used by the rollback assertions.
CREATE FUNCTION pg_temp.raise_onb_failure()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'simulated onboarding failure';
END $$;

CREATE TEMP TABLE onb_state (k text PRIMARY KEY, v text) ON COMMIT DROP;

-- ---------------------------------------------------------------------------
-- Fixtures
--   9701 alice   <-> 9702 bob    : 9750 accepted
--   9704 pending <-> 9705 pending: 9751 pending
--   9706 cancel1 <-> 9707 cancel2: 9752 cancelled
--   9708 restore1<-> 9709 restore2: 9753 cancelled, both onboarding timestamps set
--   9710 delete1 <-> 9711 delete2: 9754 cancelled, both onboarding timestamps set
--   9712 profile1<-> 9713 profile2: no partnership initially (9755 added later)
--   9714 rollback1<->9715 rollback2: 9756 accepted (rollback target)
--   9703 stranger has no partnership.
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000007001', 'onb-01@verify.local'),
  ('00000000-0000-0000-0000-000000007002', 'onb-02@verify.local'),
  ('00000000-0000-0000-0000-000000007003', 'onb-03@verify.local'),
  ('00000000-0000-0000-0000-000000007004', 'onb-04@verify.local'),
  ('00000000-0000-0000-0000-000000007005', 'onb-05@verify.local'),
  ('00000000-0000-0000-0000-000000007006', 'onb-06@verify.local'),
  ('00000000-0000-0000-0000-000000007007', 'onb-07@verify.local'),
  ('00000000-0000-0000-0000-000000007008', 'onb-08@verify.local'),
  ('00000000-0000-0000-0000-000000007009', 'onb-09@verify.local'),
  ('00000000-0000-0000-0000-000000007010', 'onb-10@verify.local'),
  ('00000000-0000-0000-0000-000000007011', 'onb-11@verify.local'),
  ('00000000-0000-0000-0000-000000007012', 'onb-12@verify.local'),
  ('00000000-0000-0000-0000-000000007013', 'onb-13@verify.local'),
  ('00000000-0000-0000-0000-000000007014', 'onb-14@verify.local'),
  ('00000000-0000-0000-0000-000000007015', 'onb-15@verify.local');

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000007001',
  '00000000-0000-0000-0000-000000007002',
  '00000000-0000-0000-0000-000000007003',
  '00000000-0000-0000-0000-000000007004',
  '00000000-0000-0000-0000-000000007005',
  '00000000-0000-0000-0000-000000007006',
  '00000000-0000-0000-0000-000000007007',
  '00000000-0000-0000-0000-000000007008',
  '00000000-0000-0000-0000-000000007009',
  '00000000-0000-0000-0000-000000007010',
  '00000000-0000-0000-0000-000000007011',
  '00000000-0000-0000-0000-000000007012',
  '00000000-0000-0000-0000-000000007013',
  '00000000-0000-0000-0000-000000007014',
  '00000000-0000-0000-0000-000000007015'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (9701, '00000000-0000-0000-0000-000000007001', 'onb-01@verify.local'),
  (9702, '00000000-0000-0000-0000-000000007002', 'onb-02@verify.local'),
  (9703, '00000000-0000-0000-0000-000000007003', 'onb-03@verify.local'),
  (9704, '00000000-0000-0000-0000-000000007004', 'onb-04@verify.local'),
  (9705, '00000000-0000-0000-0000-000000007005', 'onb-05@verify.local'),
  (9706, '00000000-0000-0000-0000-000000007006', 'onb-06@verify.local'),
  (9707, '00000000-0000-0000-0000-000000007007', 'onb-07@verify.local'),
  (9708, '00000000-0000-0000-0000-000000007008', 'onb-08@verify.local'),
  (9709, '00000000-0000-0000-0000-000000007009', 'onb-09@verify.local'),
  (9710, '00000000-0000-0000-0000-000000007010', 'onb-10@verify.local'),
  (9711, '00000000-0000-0000-0000-000000007011', 'onb-11@verify.local'),
  (9712, '00000000-0000-0000-0000-000000007012', 'onb-12@verify.local'),
  (9713, '00000000-0000-0000-0000-000000007013', 'onb-13@verify.local'),
  (9714, '00000000-0000-0000-0000-000000007014', 'onb-14@verify.local'),
  (9715, '00000000-0000-0000-0000-000000007015', 'onb-15@verify.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9701, 'Onb Alice', 'ONB701'),
  (9702, 'Onb Bob', 'ONB702'),
  (9703, 'Onb Stranger', 'ONB703'),
  (9704, 'Onb Pending One', 'ONB704'),
  (9705, 'Onb Pending Two', 'ONB705'),
  (9706, 'Onb Cancelled One', 'ONB706'),
  (9707, 'Onb Cancelled Two', 'ONB707'),
  (9708, 'Onb Restore One', 'ONB708'),
  (9709, 'Onb Restore Two', 'ONB709'),
  (9710, 'Onb Delete One', 'ONB710'),
  (9711, 'Onb Delete Two', 'ONB711'),
  (9712, 'Onb Profile One', 'ONB712'),
  (9713, 'Onb Profile Two', 'ONB713'),
  (9714, 'Onb Rollback One', 'ONB714'),
  (9715, 'Onb Rollback Two', 'ONB715');

UPDATE public.user_profiles
   SET profile_pic_url = 'https://example.invalid/onb-profile-one.png'
 WHERE user_id = 9712;

UPDATE public.user_profiles
   SET profile_onboarding_completed_at = TIMESTAMPTZ '2025-01-15T10:00:00Z'
 WHERE user_id = 9713;

INSERT INTO public.partnerships
  (id, user_id_1, user_id_2, status, anniversary_date, couple_emojis, created_at,
   cancel_requested_by, cancel_expires_at, cancel_declined_at,
   couple_onboarding_user_1_completed_at, couple_onboarding_user_2_completed_at)
VALUES
  (9750, 9701, 9702, 'accepted', DATE '2025-01-01', '❤️', TIMESTAMPTZ '2025-01-01T10:00:00Z',
   NULL, NULL, NULL, NULL, NULL),
  (9751, 9704, 9705, 'pending', NULL, '❤️', now(),
   NULL, NULL, NULL, NULL, NULL),
  (9752, 9706, 9707, 'cancelled', DATE '2024-12-12', '❤️', now(),
   9706, now() + interval '1 day', NULL, NULL, NULL),
  (9753, 9708, 9709, 'cancelled', DATE '2025-03-03', '❤️', now(),
   9708, now() + interval '1 day', NULL,
   TIMESTAMPTZ '2025-03-01T10:00:00Z', TIMESTAMPTZ '2025-04-01T10:00:00Z'),
  (9754, 9710, 9711, 'cancelled', DATE '2025-05-05', '❤️', now(),
   9710, now() + interval '1 day', NULL,
   TIMESTAMPTZ '2025-05-01T10:00:00Z', TIMESTAMPTZ '2025-06-01T10:00:00Z'),
  (9756, 9714, 9715, 'accepted', DATE '2020-02-02', '❤️', TIMESTAMPTZ '2020-02-02T08:00:00Z',
   NULL, NULL, NULL, NULL, NULL);

-- Pre-flight: reject a fixture that did not load as intended.
DO $$
BEGIN
  IF (SELECT count(*) FROM public.users WHERE id BETWEEN 9701 AND 9715) <> 15
     OR (SELECT count(*) FROM public.user_profiles WHERE user_id BETWEEN 9701 AND 9715) <> 15
     OR (SELECT count(*) FROM public.partnerships WHERE id IN (9750, 9751, 9752, 9753, 9754, 9756)) <> 6 THEN
    RAISE EXCEPTION 'pre-flight failed: onboarding fixtures are incomplete';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE user_id BETWEEN 9701 AND 9715
      AND user_id <> 9713
      AND profile_onboarding_completed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'pre-flight failed: user_profiles onboarding default is not NULL';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
     IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'pre-flight failed: seeded profile timestamp is missing';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.partnerships
    WHERE id IN (9750, 9751, 9752, 9756)
      AND (couple_onboarding_user_1_completed_at IS NOT NULL
           OR couple_onboarding_user_2_completed_at IS NOT NULL)
  ) THEN
    RAISE EXCEPTION 'pre-flight failed: partnerships onboarding default is not NULL';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9753)
     IS DISTINCT FROM TIMESTAMPTZ '2025-03-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9753)
        IS DISTINCT FROM TIMESTAMPTZ '2025-04-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9754)
        IS DISTINCT FROM TIMESTAMPTZ '2025-05-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9754)
        IS DISTINCT FROM TIMESTAMPTZ '2025-06-01T10:00:00Z' THEN
    RAISE EXCEPTION 'pre-flight failed: seeded partnership timestamps are missing';
  END IF;

  IF (SELECT status FROM public.partnerships WHERE id = 9750) <> 'accepted'
     OR (SELECT status FROM public.partnerships WHERE id = 9751) <> 'pending'
     OR (SELECT status FROM public.partnerships WHERE id = 9752) <> 'cancelled'
     OR (SELECT status FROM public.partnerships WHERE id = 9753) <> 'cancelled'
     OR (SELECT status FROM public.partnerships WHERE id = 9754) <> 'cancelled'
     OR (SELECT status FROM public.partnerships WHERE id = 9756) <> 'accepted' THEN
    RAISE EXCEPTION 'pre-flight failed: fixture partnership statuses are not as intended';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- A. Nullable onboarding columns and updated view shape
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_cols text[];
  v_expected text[] := ARRAY[
    'partnership_id',
    'status',
    'anniversary_date',
    'couple_emojis',
    'partner_id',
    'partner_display_name',
    'partner_profile_pic_url',
    'user_id_a',
    'user_id_b',
    'couple_onboarding_user_1_completed_at',
    'couple_onboarding_user_2_completed_at'
  ];
  v_missing text[];
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'user_profiles'
      AND column_name = 'profile_onboarding_completed_at'
      AND data_type = 'timestamp with time zone'
      AND is_nullable = 'YES'
      AND column_default IS NULL
  ) THEN
    RAISE EXCEPTION 'A failed: user_profiles.profile_onboarding_completed_at is not nullable timestamptz DEFAULT NULL';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'partnerships'
      AND column_name = 'couple_onboarding_user_1_completed_at'
      AND data_type = 'timestamp with time zone'
      AND is_nullable = 'YES'
      AND column_default IS NULL
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'partnerships'
      AND column_name = 'couple_onboarding_user_2_completed_at'
      AND data_type = 'timestamp with time zone'
      AND is_nullable = 'YES'
      AND column_default IS NULL
  ) THEN
    RAISE EXCEPTION 'A failed: partnerships onboarding columns are not nullable timestamptz DEFAULT NULL';
  END IF;

  -- Fixtures inserted without those columns must have the NULL default.
  IF (SELECT count(*) FROM public.user_profiles
      WHERE user_id BETWEEN 9701 AND 9715 AND profile_onboarding_completed_at IS NULL) <> 14 THEN
    RAISE EXCEPTION 'A failed: user_profiles onboarding default did not leave 14 fixture rows NULL';
  END IF;
  IF (SELECT count(*) FROM public.partnerships
      WHERE id IN (9750, 9751, 9752, 9756)
        AND couple_onboarding_user_1_completed_at IS NULL
        AND couple_onboarding_user_2_completed_at IS NULL) <> 4 THEN
    RAISE EXCEPTION 'A failed: partnerships onboarding default did not leave fixture rows NULL';
  END IF;

  SELECT array_agg(column_name::text ORDER BY column_name)
    INTO v_cols
  FROM information_schema.columns
  WHERE table_schema = 'public' AND table_name = 'v_active_partnership';

  SELECT array_agg(name::text)
    INTO v_missing
  FROM unnest(v_expected) AS name
  WHERE NOT (name = ANY (COALESCE(v_cols, ARRAY[]::text[])));

  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'A failed: v_active_partnership is missing columns: %', v_missing;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'v_active_partnership'
      AND c.relkind = 'v'
      AND COALESCE(c.reloptions, '{}'::text[]) @> ARRAY['security_invoker=true']
  ) THEN
    RAISE EXCEPTION 'A failed: v_active_partnership does not have security_invoker=true';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- B. Profile RPCs: display name update, atomic completion, COALESCE, rollback
-- ---------------------------------------------------------------------------
-- B1. profile_update_display_name changes only the caller's display_name.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007012","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007012', true);
SET LOCAL ROLE authenticated;
SELECT public.profile_update_display_name('Onb Profile Updated');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9712) <> 'Onb Profile Updated' THEN
    RAISE EXCEPTION 'B1 failed: profile_update_display_name did not update the caller name';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712) IS NOT NULL THEN
    RAISE EXCEPTION 'B1 failed: profile_update_display_name set the onboarding timestamp';
  END IF;
  IF (SELECT profile_pic_url FROM public.user_profiles WHERE user_id = 9712)
     IS DISTINCT FROM 'https://example.invalid/onb-profile-one.png'
     OR (SELECT partnership_code FROM public.user_profiles WHERE user_id = 9712) IS DISTINCT FROM 'ONB712' THEN
    RAISE EXCEPTION 'B1 failed: profile_update_display_name changed other profile columns';
  END IF;
  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9713) <> 'Onb Profile Two'
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
        IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'B1 failed: profile_update_display_name changed another profile';
  END IF;
  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9701) <> 'Onb Alice' THEN
    RAISE EXCEPTION 'B1 failed: unrelated fixture profile changed';
  END IF;
END $$;

-- B2. Unresolved callers are rejected before either profile RPC writes.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000070ff","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000070ff', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.profile_update_display_name('Should Fail')$q$,
  '42501', 'API-VALIDATION-003', 'profile_update_display_name unresolved caller'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.profile_complete_onboarding('Should Fail')$q$,
  '42501', 'API-VALIDATION-003', 'profile_complete_onboarding unresolved caller'
);
RESET ROLE;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE user_id BETWEEN 9701 AND 9715 AND display_name = 'Should Fail'
  ) THEN
    RAISE EXCEPTION 'B2 failed: an unresolved caller changed a profile';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712) IS NOT NULL
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
        IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'B2 failed: an unresolved caller changed profile timestamps';
  END IF;
END $$;

-- B3. Atomic personal completion sets the name and the caller's timestamp.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007012","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007012', true);
SET LOCAL ROLE authenticated;
SELECT public.profile_complete_onboarding('Onb Profile Completed');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9712) <> 'Onb Profile Completed' THEN
    RAISE EXCEPTION 'B3 failed: profile_complete_onboarding did not update the display name';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712) IS DISTINCT FROM now() THEN
    RAISE EXCEPTION 'B3 failed: profile_complete_onboarding did not stamp now()';
  END IF;
  IF (SELECT profile_pic_url FROM public.user_profiles WHERE user_id = 9712)
     IS DISTINCT FROM 'https://example.invalid/onb-profile-one.png'
     OR (SELECT partnership_code FROM public.user_profiles WHERE user_id = 9712) IS DISTINCT FROM 'ONB712' THEN
    RAISE EXCEPTION 'B3 failed: profile_complete_onboarding changed other profile columns';
  END IF;
  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9713) <> 'Onb Profile Two'
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
        IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'B3 failed: profile_complete_onboarding changed another profile';
  END IF;
END $$;

INSERT INTO onb_state
SELECT 'profile_ts_9712', profile_onboarding_completed_at::text
FROM public.user_profiles WHERE user_id = 9712;

-- B4. COALESCE preserves an existing personal timestamp across repeated calls.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007013","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007013', true);
SET LOCAL ROLE authenticated;
SELECT public.profile_complete_onboarding('Onb Profile Two Completed');
SELECT public.profile_complete_onboarding('Onb Profile Two Again');
RESET ROLE;

DO $$
DECLARE
  v_ts1 text;
BEGIN
  SELECT v INTO v_ts1 FROM onb_state WHERE k = 'profile_ts_9712';
  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9713) <> 'Onb Profile Two Again' THEN
    RAISE EXCEPTION 'B4 failed: repeated profile_complete_onboarding did not update the name';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
     IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'B4 failed: repeated profile_complete_onboarding overwrote the original timestamp';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712)::text IS DISTINCT FROM v_ts1 THEN
    RAISE EXCEPTION 'B4 failed: another user timestamp could change the caller timestamp';
  END IF;
END $$;

-- B5. Rollback: if the timestamp step fails, the display-name step is undone.
CREATE TRIGGER test_onb_fail_profile_timestamp
  BEFORE UPDATE ON public.user_profiles
  FOR EACH ROW
  WHEN (NEW.profile_onboarding_completed_at IS DISTINCT FROM OLD.profile_onboarding_completed_at)
  EXECUTE FUNCTION pg_temp.raise_onb_failure();

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007003","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007003', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.profile_complete_onboarding('Onb Rollback Name')$q$,
  'P0001', 'simulated onboarding failure', 'profile_complete_onboarding rollback'
);
RESET ROLE;

DO $$
BEGIN
  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9703) <> 'Onb Stranger'
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9703) IS NOT NULL THEN
    RAISE EXCEPTION 'B5 failed: failed personal completion left a partial display-name or timestamp update';
  END IF;
END $$;

DROP TRIGGER test_onb_fail_profile_timestamp ON public.user_profiles;

-- ---------------------------------------------------------------------------
-- C. Couple RPC rejections and composite RPC dependencies
-- ---------------------------------------------------------------------------
-- C1. Stranger rejected by all three couple RPCs.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007003","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007003', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_couple_emojis(9750, '🔥')$q$,
  '42501', 'API-VALIDATION-007', 'stranger couple emojis'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_anniversary_date(9750, DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'stranger anniversary'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9750, '🔥', DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'stranger composite onboarding'
);
RESET ROLE;

-- C2. Pending member rejected on its pending partnership.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007004","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007004', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_couple_emojis(9751, '🔥')$q$,
  '42501', 'API-VALIDATION-007', 'pending member couple emojis'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_anniversary_date(9751, DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'pending member anniversary'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9751, '🔥', DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'pending member composite onboarding'
);
RESET ROLE;

-- C3. Cancelled member rejected on its cancelled partnership.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007006","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007006', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_couple_emojis(9752, '🔥')$q$,
  '42501', 'API-VALIDATION-007', 'cancelled member couple emojis'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_anniversary_date(9752, DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'cancelled member anniversary'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9752, '🔥', DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'cancelled member composite onboarding'
);
RESET ROLE;

-- C4. Accepted non-member rejected on an accepted partnership.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007014","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007014', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_couple_emojis(9750, '🔥')$q$,
  '42501', 'API-VALIDATION-007', 'accepted non-member couple emojis'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_anniversary_date(9750, DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'accepted non-member anniversary'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9750, '🔥', DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-007', 'accepted non-member composite onboarding'
);
RESET ROLE;

-- C5. Unresolved caller rejected by all three couple RPCs.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000070ff","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000070ff', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_couple_emojis(9750, '🔥')$q$,
  '42501', 'API-VALIDATION-003', 'unresolved couple emojis'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_anniversary_date(9750, DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-003', 'unresolved anniversary'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9750, '🔥', DATE '2024-01-01')$q$,
  '42501', 'API-VALIDATION-003', 'unresolved composite onboarding'
);
RESET ROLE;

-- C6. Anon is denied all five onboarding RPCs at the grant layer.
SET LOCAL ROLE anon;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.profile_update_display_name('Anon')$q$,
  '42501', NULL::text, 'anon profile_update_display_name'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.profile_complete_onboarding('Anon')$q$,
  '42501', NULL::text, 'anon profile_complete_onboarding'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_couple_emojis(9750, '🔥')$q$,
  '42501', NULL::text, 'anon partnership_update_couple_emojis'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_update_anniversary_date(9750, DATE '2024-01-01')$q$,
  '42501', NULL::text, 'anon partnership_update_anniversary_date'
);
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9750, '🔥', DATE '2024-01-01')$q$,
  '42501', NULL::text, 'anon partnership_complete_onboarding'
);
RESET ROLE;

-- C7. The composite RPC must call both internal RPCs: without EXECUTE on either
--     one, it fails with 42501 and leaves the partnership untouched.
REVOKE EXECUTE ON FUNCTION public.partnership_update_couple_emojis(integer, text) FROM authenticated;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9750, '🥰', DATE '2024-01-01')$q$,
  '42501', NULL::text, 'composite requires couple emojis RPC'
);
RESET ROLE;
GRANT EXECUTE ON FUNCTION public.partnership_update_couple_emojis(integer, text) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.partnership_update_anniversary_date(integer, date) FROM authenticated;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9750, '🥰', DATE '2024-01-01')$q$,
  '42501', NULL::text, 'composite requires anniversary RPC'
);
RESET ROLE;
GRANT EXECUTE ON FUNCTION public.partnership_update_anniversary_date(integer, date) TO authenticated;

-- Rejected calls changed no partnership or profile state.
DO $$
BEGIN
  IF has_function_privilege('authenticated', 'public.partnership_update_couple_emojis(integer, text)', 'EXECUTE') IS NOT TRUE
     OR has_function_privilege('authenticated', 'public.partnership_update_anniversary_date(integer, date)', 'EXECUTE') IS NOT TRUE THEN
    RAISE EXCEPTION 'C failed: internal RPC grants were not restored';
  END IF;

  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2025-01-01'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'C failed: a rejected call changed partnership 9750';
  END IF;

  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9751) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9751) IS NOT NULL
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9751) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9751) IS NOT NULL THEN
    RAISE EXCEPTION 'C failed: a rejected call changed partnership 9751';
  END IF;

  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9752) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9752) IS DISTINCT FROM DATE '2024-12-12'
     OR (SELECT cancel_requested_by FROM public.partnerships WHERE id = 9752) <> 9706
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9752) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9752) IS NOT NULL THEN
    RAISE EXCEPTION 'C failed: a rejected call changed partnership 9752';
  END IF;

  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9753)
        IS DISTINCT FROM TIMESTAMPTZ '2025-03-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9753)
        IS DISTINCT FROM TIMESTAMPTZ '2025-04-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9754)
        IS DISTINCT FROM TIMESTAMPTZ '2025-05-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9754)
        IS DISTINCT FROM TIMESTAMPTZ '2025-06-01T10:00:00Z' THEN
    RAISE EXCEPTION 'C failed: a rejected call changed seeded onboarding timestamps';
  END IF;

  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9756) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9756) IS DISTINCT FROM DATE '2020-02-02'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL THEN
    RAISE EXCEPTION 'C failed: a rejected call changed partnership 9756';
  END IF;

  IF (SELECT display_name FROM public.user_profiles WHERE user_id = 9712) <> 'Onb Profile Completed'
     OR (SELECT display_name FROM public.user_profiles WHERE user_id = 9713) <> 'Onb Profile Two Again'
     OR (SELECT display_name FROM public.user_profiles WHERE user_id = 9703) <> 'Onb Stranger' THEN
    RAISE EXCEPTION 'C failed: a rejected call changed profile state';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- D. partnership_update_couple_emojis (both accepted members)
-- ---------------------------------------------------------------------------
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_update_couple_emojis(9750, '🔥');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '🔥' THEN
    RAISE EXCEPTION 'D failed: user_1 could not update couple_emojis';
  END IF;
  IF (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2025-01-01'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'D failed: emoji RPC changed other partnership fields';
  END IF;
  IF (SELECT user_id_1 FROM public.partnerships WHERE id = 9750) <> 9701
     OR (SELECT user_id_2 FROM public.partnerships WHERE id = 9750) <> 9702
     OR (SELECT status FROM public.partnerships WHERE id = 9750) <> 'accepted'
     OR (SELECT created_at FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM TIMESTAMPTZ '2025-01-01T10:00:00Z'
     OR (SELECT cancel_requested_by FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT cancel_expires_at FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT cancel_declined_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'D failed: emoji RPC changed membership, status, created_at or cancellation fields';
  END IF;
END $$;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007002","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007002', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_update_couple_emojis(9750, '😍');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '😍' THEN
    RAISE EXCEPTION 'D failed: user_2 could not update couple_emojis again';
  END IF;
  IF (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2025-01-01'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'D failed: second emoji RPC changed other partnership fields';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- E. partnership_update_anniversary_date (both accepted members)
-- ---------------------------------------------------------------------------
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_update_anniversary_date(9750, DATE '2024-04-04');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-04-04' THEN
    RAISE EXCEPTION 'E failed: user_1 could not update anniversary_date';
  END IF;
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '😍'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'E failed: anniversary RPC changed other partnership fields';
  END IF;
END $$;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007002","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007002', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_update_anniversary_date(9750, DATE '2024-05-05');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-05-05' THEN
    RAISE EXCEPTION 'E failed: user_2 could not update anniversary_date again';
  END IF;
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '😍'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'E failed: second anniversary RPC changed other partnership fields';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- F. Composite onboarding: both internal RPCs, timestamp isolation and COALESCE
-- ---------------------------------------------------------------------------
-- F1. user_id_1 confirmation sets only user_1's timestamp.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_complete_onboarding(9750, '🥰', DATE '2024-06-06');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '🥰'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-06-06' THEN
    RAISE EXCEPTION 'F1 failed: composite onboarding did not update emojis and anniversary';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM now() THEN
    RAISE EXCEPTION 'F1 failed: user_id_1 confirmation did not set user_1 timestamp to now()';
  END IF;
  IF (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'F1 failed: user_id_1 confirmation set user_2 timestamp';
  END IF;
  IF (SELECT user_id_1 FROM public.partnerships WHERE id = 9750) <> 9701
     OR (SELECT user_id_2 FROM public.partnerships WHERE id = 9750) <> 9702
     OR (SELECT status FROM public.partnerships WHERE id = 9750) <> 'accepted'
     OR (SELECT created_at FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM TIMESTAMPTZ '2025-01-01T10:00:00Z'
     OR (SELECT cancel_requested_by FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT cancel_expires_at FROM public.partnerships WHERE id = 9750) IS NOT NULL
     OR (SELECT cancel_declined_at FROM public.partnerships WHERE id = 9750) IS NOT NULL THEN
    RAISE EXCEPTION 'F1 failed: composite onboarding changed membership, status, created_at or cancellation fields';
  END IF;
END $$;

-- Seed user_1's timestamp to a distinct past value before user_2 confirms,
-- so an overwrite cannot hide behind the transaction-constant now().
UPDATE public.partnerships
   SET couple_onboarding_user_1_completed_at = TIMESTAMPTZ '2019-01-01T00:00:00Z'
 WHERE id = 9750;

-- F2. user_id_2 confirmation keeps user_1's timestamp and sets only user_2's.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007002","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007002', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_complete_onboarding(9750, '😎', DATE '2024-07-07');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '😎'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-07-07' THEN
    RAISE EXCEPTION 'F2 failed: user_2 composite onboarding did not update emojis and anniversary';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'F2 failed: user_id_2 confirmation overwrote user_1 timestamp';
  END IF;
  IF (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM now() THEN
    RAISE EXCEPTION 'F2 failed: user_id_2 confirmation did not set user_2 timestamp';
  END IF;
END $$;

-- F3. Seed distinct past timestamps so an overwrite cannot hide behind now().
UPDATE public.partnerships
   SET couple_onboarding_user_1_completed_at = TIMESTAMPTZ '2019-01-01T00:00:00Z',
       couple_onboarding_user_2_completed_at = TIMESTAMPTZ '2020-01-01T00:00:00Z'
 WHERE id = 9750;

-- Second confirmation from user_id_1 preserves both original timestamps.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_complete_onboarding(9750, '🥰', DATE '2024-08-08');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '🥰'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-08-08' THEN
    RAISE EXCEPTION 'F3 failed: later composite edit did not save shared fields';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'F3 failed: later confirmation overwrote a member onboarding timestamp';
  END IF;
END $$;

-- Second confirmation from user_id_2 also preserves both timestamps.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007002","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007002', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_complete_onboarding(9750, '😎', DATE '2024-09-09');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '😎'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-09-09' THEN
    RAISE EXCEPTION 'F4 failed: later composite edit did not save shared fields';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'F4 failed: confirmation overwrote a member onboarding timestamp';
  END IF;
END $$;

-- F5. Later single-field edits do not rewrite either timestamp.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_update_couple_emojis(9750, '🔥');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '🔥'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-09-09' THEN
    RAISE EXCEPTION 'F5 failed: later emoji edit did not save only couple_emojis';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'F5 failed: later emoji edit rewrote an onboarding timestamp';
  END IF;
END $$;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007002","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007002', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_update_anniversary_date(9750, DATE '2024-10-10');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-10-10'
     OR (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '🔥' THEN
    RAISE EXCEPTION 'F5 failed: later anniversary edit did not save only anniversary_date';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'F5 failed: later anniversary edit rewrote an onboarding timestamp';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- G. Updated v_active_partnership fields and member scoping
-- ---------------------------------------------------------------------------
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007001', true);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_count int;
  v_partner_id integer;
  v_partner_name text;
  v_partner_pic text;
  v_status text;
  v_anniversary date;
  v_emojis text;
  v_user_a integer;
  v_user_b integer;
  v_ts1 timestamptz;
  v_ts2 timestamptz;
BEGIN
  SELECT count(*) INTO v_count
  FROM public.v_active_partnership WHERE partnership_id = 9750;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'G failed: member 9701 sees % view row(s) for 9750', v_count;
  END IF;

  SELECT partner_id, partner_display_name, partner_profile_pic_url, status,
         anniversary_date, couple_emojis, user_id_a, user_id_b,
         couple_onboarding_user_1_completed_at, couple_onboarding_user_2_completed_at
    INTO v_partner_id, v_partner_name, v_partner_pic, v_status,
         v_anniversary, v_emojis, v_user_a, v_user_b, v_ts1, v_ts2
    FROM public.v_active_partnership WHERE partnership_id = 9750;

  IF v_partner_id <> 9702 OR v_partner_name <> 'Onb Bob' OR v_partner_pic IS NOT NULL THEN
    RAISE EXCEPTION 'G failed: member 9701 sees wrong partner fields: % / % / %',
      v_partner_id, v_partner_name, v_partner_pic;
  END IF;
  IF v_status <> 'accepted'
     OR v_anniversary IS DISTINCT FROM DATE '2024-10-10'
     OR v_emojis <> '🔥' THEN
    RAISE EXCEPTION 'G failed: view does not expose the updated shared fields';
  END IF;
  IF v_user_a <> 9701 OR v_user_b <> 9702 THEN
    RAISE EXCEPTION 'G failed: view has wrong member ids: % / %', v_user_a, v_user_b;
  END IF;
  IF v_ts1 IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR v_ts2 IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'G failed: view does not expose both member onboarding timestamps';
  END IF;
END $$;

RESET ROLE;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007002","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007002', true);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_partner_id integer;
  v_partner_name text;
  v_ts1 timestamptz;
  v_ts2 timestamptz;
BEGIN
  SELECT partner_id, partner_display_name, couple_onboarding_user_1_completed_at,
         couple_onboarding_user_2_completed_at
    INTO v_partner_id, v_partner_name, v_ts1, v_ts2
    FROM public.v_active_partnership WHERE partnership_id = 9750;

  IF v_partner_id <> 9701 OR v_partner_name <> 'Onb Alice' THEN
    RAISE EXCEPTION 'G failed: member 9702 sees wrong partner fields: % / %', v_partner_id, v_partner_name;
  END IF;
  IF v_ts1 IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR v_ts2 IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'G failed: member 9702 view lacks both onboarding timestamps';
  END IF;
END $$;

RESET ROLE;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007003","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007003', true);
SET LOCAL ROLE authenticated;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.v_active_partnership WHERE partnership_id = 9750) <> 0 THEN
    RAISE EXCEPTION 'G failed: stranger can read the partnership through v_active_partnership';
  END IF;
END $$;

RESET ROLE;

SET LOCAL ROLE anon;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.v_active_partnership WHERE partnership_id = 9750) <> 0 THEN
    RAISE EXCEPTION 'G failed: anon can read the partnership through v_active_partnership';
  END IF;
END $$;

RESET ROLE;

-- ---------------------------------------------------------------------------
-- H. Restored, deleted and new partnership timestamp behaviour
-- ---------------------------------------------------------------------------
-- H1. Reverting a cancellation keeps both onboarding timestamps.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007008","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007008', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_cancel_revert(9753);
RESET ROLE;

DO $$
BEGIN
  IF (SELECT status FROM public.partnerships WHERE id = 9753) <> 'accepted' THEN
    RAISE EXCEPTION 'H1 failed: partnership 9753 was not restored';
  END IF;
  IF (SELECT cancel_requested_by FROM public.partnerships WHERE id = 9753) IS NOT NULL
     OR (SELECT cancel_expires_at FROM public.partnerships WHERE id = 9753) IS NOT NULL THEN
    RAISE EXCEPTION 'H1 failed: cancellation fields were not cleared on restore';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9753)
        IS DISTINCT FROM TIMESTAMPTZ '2025-03-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9753)
        IS DISTINCT FROM TIMESTAMPTZ '2025-04-01T10:00:00Z' THEN
    RAISE EXCEPTION 'H1 failed: restored partnership lost an onboarding timestamp';
  END IF;
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9753) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9753) IS DISTINCT FROM DATE '2025-03-03' THEN
    RAISE EXCEPTION 'H1 failed: restore changed shared fields';
  END IF;
END $$;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007008","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007008', true);
SET LOCAL ROLE authenticated;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.v_active_partnership WHERE partnership_id = 9753) <> 1 THEN
    RAISE EXCEPTION 'H1 failed: restored partnership is not visible in v_active_partnership';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.v_active_partnership WHERE partnership_id = 9753)
        IS DISTINCT FROM TIMESTAMPTZ '2025-03-01T10:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.v_active_partnership WHERE partnership_id = 9753)
        IS DISTINCT FROM TIMESTAMPTZ '2025-04-01T10:00:00Z'
     OR (SELECT partner_id FROM public.v_active_partnership WHERE partnership_id = 9753) <> 9709 THEN
    RAISE EXCEPTION 'H1 failed: restored partnership view fields are wrong';
  END IF;
END $$;

RESET ROLE;

-- H2. Deleting the partnership row removes its onboarding timestamps with it.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.partnerships WHERE id = 9754) THEN
    RAISE EXCEPTION 'H2 failed: fixture partnership 9754 missing before delete';
  END IF;
END $$;

SELECT public.partnership_cancel_accept(9754, 9711);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.partnerships WHERE id = 9754) THEN
    RAISE EXCEPTION 'H2 failed: partnership 9754 still exists after cancel accept';
  END IF;
  IF (SELECT count(*) FROM public.user_profiles WHERE user_id IN (9710, 9711)) <> 2 THEN
    RAISE EXCEPTION 'H2 failed: deleting the partnership removed a member profile';
  END IF;
END $$;

-- H3. A new partnership starts with both onboarding timestamps NULL and does
--     not reset the members' already-completed personal onboarding.
INSERT INTO public.partnerships
  (id, user_id_1, user_id_2, status, anniversary_date, couple_emojis)
VALUES
  (9755, 9712, 9713, 'accepted', DATE '2026-01-01', '❤️');

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.partnerships
    WHERE id = 9755 AND user_id_1 = 9712 AND user_id_2 = 9713
  ) THEN
    RAISE EXCEPTION 'H3 failed: new partnership 9755 was not inserted';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9755) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9755) IS NOT NULL THEN
    RAISE EXCEPTION 'H3 failed: a new partnership did not start with NULL onboarding timestamps';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712) IS NULL
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
        IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'H3 failed: a new partnership reset personal onboarding timestamps';
  END IF;
END $$;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007012","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007012', true);
SET LOCAL ROLE authenticated;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.v_active_partnership WHERE partnership_id = 9755) <> 1 THEN
    RAISE EXCEPTION 'H3 failed: new partnership is not visible in v_active_partnership';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.v_active_partnership WHERE partnership_id = 9755) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.v_active_partnership WHERE partnership_id = 9755) IS NOT NULL
     OR (SELECT partner_id FROM public.v_active_partnership WHERE partnership_id = 9755) <> 9713 THEN
    RAISE EXCEPTION 'H3 failed: new partnership view fields are wrong';
  END IF;
END $$;

RESET ROLE;

-- H4. user_id_2 confirming first on a fresh partnership sets only user_2's
--     timestamp and leaves user_id_1 NULL.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007013","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007013', true);
SET LOCAL ROLE authenticated;
SELECT public.partnership_complete_onboarding(9755, '💖', DATE '2026-02-02');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9755) <> '💖'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9755) IS DISTINCT FROM DATE '2026-02-02' THEN
    RAISE EXCEPTION 'H4 failed: user_id_2 first confirmation did not update shared fields';
  END IF;
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9755) IS NOT NULL THEN
    RAISE EXCEPTION 'H4 failed: user_id_2 first confirmation set user_1 timestamp';
  END IF;
  IF (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9755) IS DISTINCT FROM now() THEN
    RAISE EXCEPTION 'H4 failed: user_id_2 first confirmation did not set user_2 timestamp';
  END IF;
  IF (SELECT user_id_1 FROM public.partnerships WHERE id = 9755) <> 9712
     OR (SELECT user_id_2 FROM public.partnerships WHERE id = 9755) <> 9713
     OR (SELECT status FROM public.partnerships WHERE id = 9755) <> 'accepted' THEN
    RAISE EXCEPTION 'H4 failed: user_id_2 confirmation changed identity or status';
  END IF;
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712) IS NULL
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
        IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'H4 failed: couple confirmation reset personal onboarding timestamps';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- I. Rollback: failure inside either internal update rolls everything back
-- ---------------------------------------------------------------------------
-- I1. Emoji update fails first: nothing is written.
CREATE TRIGGER test_onb_fail_partnership_emojis
  BEFORE UPDATE ON public.partnerships
  FOR EACH ROW
  WHEN (NEW.couple_emojis IS DISTINCT FROM OLD.couple_emojis)
  EXECUTE FUNCTION pg_temp.raise_onb_failure();

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007014","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007014', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9756, '😡', DATE '1999-09-09')$q$,
  'P0001', 'simulated onboarding failure', 'composite rollback on emoji update failure'
);
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9756) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9756) IS DISTINCT FROM DATE '2020-02-02'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL THEN
    RAISE EXCEPTION 'I1 failed: failed emoji update left a partial change';
  END IF;
END $$;

DROP TRIGGER test_onb_fail_partnership_emojis ON public.partnerships;

-- I2. Anniversary update fails after the emoji update succeeded: the emoji
--     update must roll back too.
CREATE TRIGGER test_onb_fail_partnership_anniversary
  BEFORE UPDATE ON public.partnerships
  FOR EACH ROW
  WHEN (NEW.anniversary_date IS DISTINCT FROM OLD.anniversary_date)
  EXECUTE FUNCTION pg_temp.raise_onb_failure();

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007014","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007014', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9756, '😡', DATE '1999-09-09')$q$,
  'P0001', 'simulated onboarding failure', 'composite rollback on anniversary update failure'
);
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9756) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9756) IS DISTINCT FROM DATE '2020-02-02'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL THEN
    RAISE EXCEPTION 'I2 failed: anniversary failure did not roll back the earlier emoji update';
  END IF;
END $$;

DROP TRIGGER test_onb_fail_partnership_anniversary ON public.partnerships;

-- I3. Timestamp update fails after both internal RPCs succeeded: both shared
--     field updates must roll back too.
CREATE TRIGGER test_onb_fail_partnership_timestamps
  BEFORE UPDATE ON public.partnerships
  FOR EACH ROW
  WHEN (NEW.couple_onboarding_user_1_completed_at IS DISTINCT FROM OLD.couple_onboarding_user_1_completed_at
        OR NEW.couple_onboarding_user_2_completed_at IS DISTINCT FROM OLD.couple_onboarding_user_2_completed_at)
  EXECUTE FUNCTION pg_temp.raise_onb_failure();

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007014","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007014', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$SELECT public.partnership_complete_onboarding(9756, '😡', DATE '1999-09-09')$q$,
  'P0001', 'simulated onboarding failure', 'composite rollback on timestamp update failure'
);
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9756) <> '❤️'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9756) IS DISTINCT FROM DATE '2020-02-02'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9756) IS NOT NULL THEN
    RAISE EXCEPTION 'I3 failed: timestamp failure did not roll back emojis and anniversary';
  END IF;
END $$;

DROP TRIGGER test_onb_fail_partnership_timestamps ON public.partnerships;

-- ---------------------------------------------------------------------------
-- J. Onboarding timestamps are not client-writable columns
-- ---------------------------------------------------------------------------
-- J1. The column grants expose only the legitimate write columns, the
--     timestamp-stamping helpers are SECURITY DEFINER with a fixed search_path,
--     and privileged roles keep write access.
DO $$
DECLARE
  v_state text;
BEGIN
  IF has_table_privilege('authenticated', 'public.user_profiles', 'UPDATE')
     OR has_table_privilege('anon', 'public.user_profiles', 'UPDATE')
     OR has_table_privilege('authenticated', 'public.partnerships', 'UPDATE')
     OR has_table_privilege('anon', 'public.partnerships', 'UPDATE') THEN
    RAISE EXCEPTION 'J1 failed: a client role still holds table-level UPDATE';
  END IF;

  IF has_column_privilege('authenticated', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE')
     OR has_column_privilege('anon', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE') THEN
    RAISE EXCEPTION 'J1 failed: profile_onboarding_completed_at is client-writable';
  END IF;

  IF has_column_privilege('authenticated', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE')
     OR has_column_privilege('anon', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR has_column_privilege('anon', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE') THEN
    RAISE EXCEPTION 'J1 failed: a couple onboarding timestamp is client-writable';
  END IF;

  IF has_column_privilege('anon', 'public.user_profiles', 'display_name', 'UPDATE')
     OR has_column_privilege('anon', 'public.partnerships', 'status', 'UPDATE') THEN
    RAISE EXCEPTION 'J1 failed: anon still holds a column UPDATE grant';
  END IF;

  IF NOT has_column_privilege('authenticated', 'public.user_profiles', 'display_name', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.user_profiles', 'profile_pic_url', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.partnerships', 'couple_emojis', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.partnerships', 'anniversary_date', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.partnerships', 'status', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.partnerships', 'cancel_requested_by', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.partnerships', 'cancel_expires_at', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.partnerships', 'cancel_declined_at', 'UPDATE') THEN
    RAISE EXCEPTION 'J1 failed: a necessary client UPDATE column lost its grant';
  END IF;

  IF NOT has_column_privilege('service_role', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE')
     OR NOT has_column_privilege('service_role', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR NOT has_column_privilege('service_role', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE')
     OR NOT has_column_privilege('postgres', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE')
     OR NOT has_column_privilege('postgres', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR NOT has_column_privilege('postgres', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE') THEN
    RAISE EXCEPTION 'J1 failed: a privileged role lost UPDATE on an onboarding timestamp';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'private'
       AND p.proname = 'profile_stamp_onboarding'
       AND p.prosecdef
       AND p.proconfig @> ARRAY['search_path=public']
  ) OR NOT EXISTS (
    SELECT 1
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'private'
       AND p.proname = 'partnership_stamp_onboarding'
       AND p.prosecdef
       AND p.proconfig @> ARRAY['search_path=public']
  ) THEN
    RAISE EXCEPTION 'J1 failed: onboarding stamping helpers are not fixed-path SECURITY DEFINER';
  END IF;

  IF NOT has_function_privilege('authenticated', 'private.profile_stamp_onboarding()', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'private.partnership_stamp_onboarding(integer)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'private.profile_stamp_onboarding()', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'private.partnership_stamp_onboarding(integer)', 'EXECUTE')
     OR has_function_privilege('anon', 'private.profile_stamp_onboarding()', 'EXECUTE')
     OR has_function_privilege('anon', 'private.partnership_stamp_onboarding(integer)', 'EXECUTE') THEN
    RAISE EXCEPTION 'J1 failed: private stamping helper grants are wrong';
  END IF;

  IF NOT has_schema_privilege('service_role', 'private', 'USAGE')
     OR NOT has_schema_privilege('authenticated', 'private', 'USAGE')
     OR has_schema_privilege('anon', 'private', 'USAGE') THEN
    RAISE EXCEPTION 'J1 failed: private schema USAGE grants are wrong';
  END IF;
END $$;

-- J2. An authenticated user cannot stamp their own profile or another user's
--     profile directly, even alongside an allowed column.
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007012","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007012', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$UPDATE public.user_profiles SET profile_onboarding_completed_at = now() + interval '1 day' WHERE user_id = 9712$q$,
  '42501', NULL::text, 'direct own profile onboarding timestamp'
);
SELECT pg_temp.onb_expect_fail(
  $q$UPDATE public.user_profiles SET profile_onboarding_completed_at = now() WHERE user_id = 9713$q$,
  '42501', NULL::text, 'direct other profile onboarding timestamp'
);
SELECT pg_temp.onb_expect_fail(
  $q$UPDATE public.user_profiles SET display_name = 'Should Not Save', profile_onboarding_completed_at = now() WHERE user_id = 9712$q$,
  '42501', NULL::text, 'mixed profile update including onboarding timestamp'
);
RESET ROLE;

DO $$
DECLARE
  v_ts text;
BEGIN
  SELECT v INTO v_ts FROM onb_state WHERE k = 'profile_ts_9712';
  IF (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712)::text IS DISTINCT FROM v_ts
     OR (SELECT display_name FROM public.user_profiles WHERE user_id = 9712) <> 'Onb Profile Completed'
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9713)
        IS DISTINCT FROM TIMESTAMPTZ '2025-01-15T10:00:00Z' THEN
    RAISE EXCEPTION 'J2 failed: a denied direct profile update changed profile state';
  END IF;
END $$;

-- J3. A member cannot stamp either partnership onboarding timestamp directly,
--     including the partner's column or a mixed update with an allowed column.
INSERT INTO onb_state
SELECT 'partnership_9750_emojis', couple_emojis
FROM public.partnerships WHERE id = 9750;

SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000007002","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000007002', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.onb_expect_fail(
  $q$UPDATE public.partnerships SET couple_onboarding_user_1_completed_at = now() WHERE id = 9750$q$,
  '42501', NULL::text, 'partner sets user_1 onboarding timestamp'
);
SELECT pg_temp.onb_expect_fail(
  $q$UPDATE public.partnerships SET couple_onboarding_user_2_completed_at = now() + interval '1 day' WHERE id = 9750$q$,
  '42501', NULL::text, 'direct own couple onboarding timestamp'
);
SELECT pg_temp.onb_expect_fail(
  $q$UPDATE public.partnerships SET couple_emojis = 'xx', couple_onboarding_user_1_completed_at = now() WHERE id = 9750$q$,
  '42501', NULL::text, 'mixed partnership update including onboarding timestamp'
);
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z'
     OR (SELECT couple_emojis FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM (SELECT v FROM onb_state WHERE k = 'partnership_9750_emojis') THEN
    RAISE EXCEPTION 'J3 failed: a denied direct partnership update changed partnership state';
  END IF;
END $$;

-- J4. service_role keeps its direct write path for the protected timestamps.
SET LOCAL ROLE service_role;
UPDATE public.partnerships
   SET couple_onboarding_user_1_completed_at = TIMESTAMPTZ '2025-12-12T00:00:00Z'
 WHERE id = 9756;
UPDATE public.user_profiles
   SET profile_onboarding_completed_at = TIMESTAMPTZ '2025-12-12T00:00:00Z'
 WHERE user_id = 9712;
RESET ROLE;

DO $$
BEGIN
  IF (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9756)
        IS DISTINCT FROM TIMESTAMPTZ '2025-12-12T00:00:00Z'
     OR (SELECT profile_onboarding_completed_at FROM public.user_profiles WHERE user_id = 9712)
        IS DISTINCT FROM TIMESTAMPTZ '2025-12-12T00:00:00Z' THEN
    RAISE EXCEPTION 'J4 failed: service_role could not update a protected onboarding timestamp';
  END IF;
END $$;

-- Final fixture integrity before the rollback.
DO $$
BEGIN
  IF (SELECT count(*) FROM public.partnerships WHERE id BETWEEN 9750 AND 9756) <> 6 THEN
    RAISE EXCEPTION 'final failed: fixture partnership row count is wrong';
  END IF;
  IF EXISTS (SELECT 1 FROM public.partnerships WHERE id = 9754) THEN
    RAISE EXCEPTION 'final failed: deleted partnership 9754 is present';
  END IF;
  IF (SELECT status FROM public.partnerships WHERE id = 9753) <> 'accepted'
     OR (SELECT status FROM public.partnerships WHERE id = 9751) <> 'pending'
     OR (SELECT status FROM public.partnerships WHERE id = 9752) <> 'cancelled' THEN
    RAISE EXCEPTION 'final failed: unexpected partnership statuses';
  END IF;
  IF (SELECT couple_emojis FROM public.partnerships WHERE id = 9750) <> '🔥'
     OR (SELECT anniversary_date FROM public.partnerships WHERE id = 9750) IS DISTINCT FROM DATE '2024-10-10'
     OR (SELECT couple_onboarding_user_1_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2019-01-01T00:00:00Z'
     OR (SELECT couple_onboarding_user_2_completed_at FROM public.partnerships WHERE id = 9750)
        IS DISTINCT FROM TIMESTAMPTZ '2020-01-01T00:00:00Z' THEN
    RAISE EXCEPTION 'final failed: partnership 9750 is not in its expected final state';
  END IF;
  IF (SELECT count(*) FROM public.user_profiles WHERE user_id BETWEEN 9701 AND 9715) <> 15 THEN
    RAISE EXCEPTION 'final failed: fixture profiles are incomplete';
  END IF;
END $$;

ROLLBACK;

SELECT 'onboarding-complete: passed (A schema+view shape, B profile RPCs+COALESCE+rollback, C rejections+composite dependencies, D emoji RPC, E anniversary RPC, F composite+timestamp isolation+COALESCE, G view fields, H restored/deleted/new partnership, I internal-update rollback, J protected timestamp column grants and privileged access)' AS result;
