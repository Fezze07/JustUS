-- =============================================================================
-- RLS policy matrix: catalog-level invariants across every public table
-- =============================================================================
-- Run against the Supabase database (psql, Supabase MCP execute_sql, or the
-- SQL editor as `postgres`). Everything runs inside a transaction that is
-- ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/rls_policy_matrix.test.sql
--
-- This is a structural sweep rather than a behavioural one. The per-table
-- behaviour lives in the other files in this directory; what is checked here is
-- that no table can quietly fall out of protection, and that the shape of the
-- policy set still matches what the RLS doc describes.
--
-- Invariants asserted:
--   1. every public base table has RLS enabled;
--   2. every RLS-enabled public table a client role can read still has at least
--      one policy (RLS with no policy denies everything, which is a silent
--      outage rather than a leak). Backend-only tables, where neither anon nor
--      authenticated holds SELECT, are exempt because deny-all is their
--      intent;
--   3. every FOR ALL policy carries an explicit WITH CHECK, which is the fix
--      from finding 2.3;
--   4. the only tables an unauthenticated role may read without restriction are
--      the three public catalogs;
--   5. any other policy reachable by anon/public must be gated on the caller's
--      identity, so an accidental USING (true) on user data fails here;
--   6. service_role keeps the RLS bypass;
--   7. the only DELETE-granting policy on `partnerships` is the pending-only
--      one, so an accepted/cancelled pair cannot be destroyed from the client;
--   8. user_devices is backend-only: one deny-all policy, no anon/authenticated
--      table privileges, and service_role/postgres keep the access they need;
--   9. drive_items is read-only for clients: one SELECT policy for authenticated,
--      SELECT-only grants, and service_role/postgres keep full write access;
--   10. game_questions, missyou, moods and emojis are read-only for clients:
--       one SELECT policy each, authenticated keeps SELECT only, anon holds no
--       privilege, and service_role/postgres keep the full write set;
--   11. every identity-dependent policy targets `authenticated` only, so anon
--       is denied by the absence of an applicable policy rather than by the
--       predicate alone (todo 39.4);
--   12. the backend-only tables grant anon/authenticated nothing, keep the
--       service_role access their flows need, and the notifications sequence is
--       closed to client roles (todo 39.5);
--   13. the read-only tables and views grant clients SELECT only, and
--       users_id_seq is closed to them (todo 39.6);
--   14. new objects created by postgres inherit no PUBLIC/anon/authenticated
--       default privileges, globally and in public, while service_role keeps
--       the grants its flows need in public. supabase_admin is platform-managed
--       and keeps its documented baseline (todo 39.7);
--   15. the tables clients still write to keep the DML their RLS policies use,
--       no client role holds TRUNCATE/REFERENCES/TRIGGER/MAINTAIN (TRUNCATE
--       bypasses RLS), and service_role/postgres keep the full set (todo 39.8).
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 1 + 2: RLS is enabled everywhere, and every enabled table has a policy
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r             record;
  v_no_rls      text := '';
  v_no_policy   text := '';
  v_tables      int := 0;
BEGIN
  FOR r IN
    SELECT c.relname AS tbl, c.relrowsecurity
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'r'
    ORDER BY c.relname
  LOOP
    v_tables := v_tables + 1;

    IF NOT r.relrowsecurity THEN
      v_no_rls := v_no_rls || r.tbl || ', ';
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_policies p
      WHERE p.schemaname = 'public' AND p.tablename = r.tbl
    ) AND (
      has_table_privilege('anon', format('public.%I', r.tbl), 'SELECT')
      OR has_table_privilege('authenticated', format('public.%I', r.tbl), 'SELECT')
    ) THEN
      v_no_policy := v_no_policy || r.tbl || ', ';
    END IF;
  END LOOP;

  -- Guard against a sweep that iterated over nothing.
  IF v_tables < 20 THEN
    RAISE EXCEPTION 'sweep aborted: only % public tables were found; the catalog query is not matching what it should', v_tables;
  END IF;

  IF v_no_rls <> '' THEN
    RAISE EXCEPTION '1 failed: public tables without RLS enabled: %', v_no_rls;
  END IF;

  IF v_no_policy <> '' THEN
    RAISE EXCEPTION '2 failed: RLS-enabled public tables with no policy at all: %', v_no_policy;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 3: no FOR ALL policy may rely on an implicit WITH CHECK
--
--    pg_policies.with_check is NULL when the policy omits WITH CHECK. For a
--    permissive FOR ALL policy Postgres then reuses USING as the check, which
--    is correct only by coincidence of the USING expression; an explicit check
--    is what finding 2.3 fixed, so a regression here must fail.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r record;
  v_offenders text := '';
  v_count     int := 0;
BEGIN
  FOR r IN
    SELECT tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND cmd = 'ALL'
      AND with_check IS NULL
    ORDER BY tablename, policyname
  LOOP
    v_offenders := v_offenders || r.tablename || '/' || r.policyname || ', ';
    v_count := v_count + 1;
  END LOOP;

  IF v_count > 0 THEN
    RAISE EXCEPTION '3 failed: % FOR ALL policy/policies without an explicit WITH CHECK: %', v_count, v_offenders;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 4: the set of tables with an unrestricted USING (true) SELECT policy is
--    exactly the three public catalogs, and nothing else.
--
--    This asserts the policy shape, not reachability: `emojis` keeps its public
--    policy but no longer grants SELECT to anon (todo 39.3), so anon reads the
--    `roles` and `game_question_bank` catalogs only.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r            record;
  v_unrestr    text := '';
  v_expected   text[] := ARRAY['emojis', 'game_question_bank', 'roles'];
  v_found      text[] := '{}';
  i            int;
BEGIN
  FOR r IN
    SELECT DISTINCT tablename
    FROM pg_policies
    WHERE schemaname = 'public'
      AND cmd = 'SELECT'
      AND btrim(qual) = 'true'
      AND (roles::text LIKE '%anon%' OR roles::text LIKE '%public%')
    ORDER BY tablename
  LOOP
    v_found := v_found || r.tablename;

    IF NOT (r.tablename = ANY (v_expected)) THEN
      v_unrestr := v_unrestr || r.tablename || ', ';
    END IF;
  END LOOP;

  IF v_unrestr <> '' THEN
    RAISE EXCEPTION '4 failed: these tables are readable by anon with USING (true) but are not public catalogs: %', v_unrestr;
  END IF;

  -- The allowlist must not silently shrink either: if a catalog table loses
  -- its public read policy, the app loses data it needs.
  FOR i IN 1 .. array_length(v_expected, 1)
  LOOP
    IF NOT (v_expected[i] = ANY (v_found)) THEN
      RAISE EXCEPTION '4 failed: expected public-catalog read policy on % is missing', v_expected[i];
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 5: every other anon/public policy must be gated on the caller's identity.
--
--    An identity gate means the USING or WITH CHECK expression references one of
--    the constructs this schema actually gates with:
--      * user_current_id() / auth.uid() / auth.role() / auth.jwt()  -- ownership
--      * partnership_is_member() / partnership_is_partner() / is_related_user() -- relationship
--      * the bare literal false                                     -- deny-all
--    Anything else on a non-catalog table is an unconditional grant to
--    unauthenticated callers. The blunt version of this check (USING (true)) is
--    invariant 4 above; this one catches USING (some_literal_expression).
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r          record;
  v_offender text := '';
  v_count    int := 0;
BEGIN
  FOR r IN
    SELECT tablename, policyname, cmd,
           coalesce(qual, '')         AS using_expr,
           coalesce(with_check, '')   AS check_expr
    FROM pg_policies
    WHERE schemaname = 'public'
      AND (roles::text LIKE '%anon%' OR roles::text LIKE '%public%')
      AND btrim(coalesce(qual, '')) <> 'true'
    ORDER BY tablename, cmd, policyname
  LOOP
    -- Skip the three catalogs; only their SELECT policies are unrestricted, and
    -- those were excluded above by the USING (true) filter.
    IF r.tablename = ANY (ARRAY['emojis', 'game_question_bank', 'roles']) THEN
      CONTINUE;
    END IF;

    IF (r.using_expr || ' ' || r.check_expr)
         !~* 'user_current_id|auth\.uid\(\)|auth\.role\(\)|auth\.jwt\(\)|partnership_is_member|partnership_is_partner|is_related_user|(^|[^a-z_])false([^a-z_]|$)' THEN
      v_offender := v_offender || r.tablename || '/' || r.policyname || ' (' || r.cmd || '), ';
      v_count := v_count + 1;
    END IF;
  END LOOP;

  IF v_count > 0 THEN
    RAISE EXCEPTION '5 failed: % anon/public policy/policies are not gated on the caller identity: %',
      v_count, v_offender;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 6: service_role keeps the RLS bypass. Losing it would silently break the
--    backend rather than leak data, but it is the more likely regression.
--    Done at the top level because SET ROLE is a utility command and cannot be
--    issued as a static statement inside a plpgsql block.
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000101', 'a@matrix-test.local'),
  ('00000000-0000-0000-0000-000000000102', 'b@matrix-test.local');
DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000101',
  '00000000-0000-0000-0000-000000000102'
);
INSERT INTO public.users (id, auth_id, email) VALUES
  (9101, '00000000-0000-0000-0000-000000000101', 'a@matrix-test.local'),
  (9102, '00000000-0000-0000-0000-000000000102', 'b@matrix-test.local');
INSERT INTO public.partnerships (id, user_id_1, user_id_2, status) VALUES
  (9101, 9101, 9102, 'accepted');

SET LOCAL ROLE service_role;

DO $$
DECLARE
  v_users      bigint;
  v_partner_id integer;
BEGIN
  SELECT count(*) INTO v_users FROM public.users WHERE id IN (9101, 9102);
  IF v_users <> 2 THEN
    RAISE EXCEPTION '6 failed: service_role sees % of the 2 fixture users', v_users;
  END IF;

  SELECT public.partnership_get_accepted_partner(9101) INTO v_partner_id;
  IF v_partner_id IS DISTINCT FROM 9102 THEN
    RAISE EXCEPTION '6 failed: service_role partnership_get_accepted_partner returned %, expected 9102',
      coalesce(v_partner_id::text, 'NULL');
  END IF;
END $$;

RESET ROLE;

-- ---------------------------------------------------------------------------
-- 7: the only DELETE-granting policy on partnerships is pending-only.
--
--    A second permissive DELETE (or FOR ALL) policy would widen the delete
--    surface without touching the reviewed policy, so the count is asserted
--    too, not just the definition of the known policy.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r          record;
  v_count    int := 0;
  v_offend   text := '';
BEGIN
  FOR r IN
    SELECT policyname, qual
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'partnerships'
      AND cmd IN ('DELETE', 'ALL')
    ORDER BY policyname
  LOOP
    v_count := v_count + 1;

    IF r.policyname <> 'partnerships_delete_own'
       OR coalesce(r.qual, '') !~* 'status.*=.*''pending''' THEN
      v_offend := v_offend || r.policyname || ', ';
    END IF;
  END LOOP;

  IF v_count <> 1 OR v_offend <> '' THEN
    RAISE EXCEPTION '7 failed: expected only the pending-only partnerships_delete_own, found % DELETE-granting policy/policies (offending: %)',
      v_count, coalesce(nullif(v_offend, ''), 'none');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 8: user_devices is backend-only.
--
--    The four self-scoped policies are gone, replaced by a single deny-all
--    policy, and the client roles lost every table privilege. Backend device
--    management uses service_role, so it must keep SELECT/INSERT/UPDATE/DELETE
--    (and TRUNCATE) while anon and authenticated keep none.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_policies int;
  v_policy   record;
  v_priv     text;
  v_bad      text := '';
BEGIN
  SELECT count(*) INTO v_policies
  FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'user_devices';

  IF v_policies <> 1 THEN
    RAISE EXCEPTION '8 failed: expected 1 backend-only policy on user_devices, found %', v_policies;
  END IF;

  SELECT policyname, cmd, qual, with_check
  INTO v_policy
  FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'user_devices';

  IF v_policy.policyname <> 'backend_only_user_devices'
     OR v_policy.cmd <> 'ALL'
     OR btrim(coalesce(v_policy.qual, '')) <> 'false'
     OR btrim(coalesce(v_policy.with_check, '')) <> 'false' THEN
    RAISE EXCEPTION '8 failed: unexpected user_devices policy shape: % / % / % / %',
      v_policy.policyname, v_policy.cmd, v_policy.qual, v_policy.with_check;
  END IF;

  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
  LOOP
    IF has_table_privilege('anon', 'public.user_devices', v_priv)
       OR has_table_privilege('authenticated', 'public.user_devices', v_priv) THEN
      v_bad := v_bad || 'client role still has ' || v_priv || ', ';
    END IF;

    IF NOT has_table_privilege('service_role', 'public.user_devices', v_priv) THEN
      v_bad := v_bad || 'service_role missing ' || v_priv || ', ';
    END IF;

    IF NOT has_table_privilege('postgres', 'public.user_devices', v_priv) THEN
      v_bad := v_bad || 'postgres missing ' || v_priv || ', ';
    END IF;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '8 failed: user_devices privilege mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 9: drive_items is read-only for clients.
--
--     The FOR ALL policy was replaced by a SELECT-only policy, and the client
--     roles lost every write privilege (plus TRUNCATE, which RLS never
--     protects). Backend uploads and deletions use service_role, so it must keep
--     the full set while authenticated keeps SELECT only.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_policies int;
  v_policy   record;
  v_priv     text;
  v_write    text;
  v_bad      text := '';
BEGIN
  SELECT count(*) INTO v_policies
  FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'drive_items';

  IF v_policies <> 1 THEN
    RAISE EXCEPTION '9 failed: expected 1 read-only policy on drive_items, found %', v_policies;
  END IF;

  SELECT policyname, cmd, roles::text AS roles, qual
  INTO v_policy
  FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'drive_items';

  IF v_policy.policyname <> 'drive_items_related_select'
     OR v_policy.cmd <> 'SELECT'
     OR v_policy.roles NOT LIKE '%authenticated%'
     OR v_policy.roles LIKE '%anon%'
     OR v_policy.roles LIKE '%public%'
     OR coalesce(v_policy.qual, '') !~* 'partnership_is_member\(partnership_id\)' THEN
    RAISE EXCEPTION '9 failed: unexpected drive_items policy shape: % / % / % / %',
      v_policy.policyname, v_policy.cmd, v_policy.roles, v_policy.qual;
  END IF;

  IF NOT has_table_privilege('authenticated', 'public.drive_items', 'SELECT') THEN
    v_bad := v_bad || 'authenticated missing SELECT, ';
  END IF;

  FOREACH v_write IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                 'REFERENCES', 'TRIGGER', 'MAINTAIN']
  LOOP
    IF has_table_privilege('authenticated', 'public.drive_items', v_write)
       OR has_table_privilege('anon', 'public.drive_items', v_write) THEN
      v_bad := v_bad || 'client role still has ' || v_write || ', ';
    END IF;
  END LOOP;

  IF has_table_privilege('anon', 'public.drive_items', 'SELECT') THEN
    v_bad := v_bad || 'anon still has SELECT, ';
  END IF;

  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
  LOOP
    IF NOT has_table_privilege('service_role', 'public.drive_items', v_priv) THEN
      v_bad := v_bad || 'service_role missing ' || v_priv || ', ';
    END IF;

    IF NOT has_table_privilege('postgres', 'public.drive_items', v_priv) THEN
      v_bad := v_bad || 'postgres missing ' || v_priv || ', ';
    END IF;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '9 failed: drive_items privilege mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 10: game_questions, missyou, moods and emojis are read-only for clients.
--
--     The write policies and grants are gone; each table keeps exactly one
--     SELECT policy and authenticated keeps SELECT only. Writes run through the
--     SECURITY DEFINER RPCs using postgres/service_role access.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_table    text;
  v_policy   record;
  v_count    int;
  v_priv     text;
  v_bad      text := '';
BEGIN
  FOREACH v_table IN ARRAY ARRAY['game_questions', 'missyou', 'moods', 'emojis']
  LOOP
    SELECT count(*) INTO v_count
    FROM pg_policies
    WHERE schemaname = 'public' AND tablename = v_table;

    IF v_count <> 1 THEN
      v_bad := v_bad || v_table || ' has ' || v_count || ' policies, ';
      CONTINUE;
    END IF;

    SELECT policyname, cmd, roles::text AS roles
    INTO v_policy
    FROM pg_policies
    WHERE schemaname = 'public' AND tablename = v_table;

    IF v_policy.cmd <> 'SELECT'
       OR v_policy.roles LIKE '%anon%'
       OR (v_table <> 'emojis' AND v_policy.roles NOT LIKE '%authenticated%')
       OR (v_table = 'emojis' AND v_policy.policyname <> 'Public read access') THEN
      v_bad := v_bad || v_table || ' policy ' || v_policy.policyname || ' / ' ||
        v_policy.cmd || ' / ' || v_policy.roles || ', ';
    END IF;

    IF NOT has_table_privilege('authenticated', 'public.' || v_table, 'SELECT') THEN
      v_bad := v_bad || v_table || ' authenticated missing SELECT, ';
    END IF;

    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                  'REFERENCES', 'TRIGGER', 'MAINTAIN']
    LOOP
      IF has_table_privilege('authenticated', 'public.' || v_table, v_priv)
         OR has_table_privilege('anon', 'public.' || v_table, v_priv) THEN
        v_bad := v_bad || v_table || ' client role still has ' || v_priv || ', ';
      END IF;
    END LOOP;

    IF has_table_privilege('anon', 'public.' || v_table, 'SELECT') THEN
      v_bad := v_bad || v_table || ' anon still has SELECT, ';
    END IF;

    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                  'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
    LOOP
      IF NOT has_table_privilege('service_role', 'public.' || v_table, v_priv) THEN
        v_bad := v_bad || v_table || ' service_role missing ' || v_priv || ', ';
      END IF;

      IF NOT has_table_privilege('postgres', 'public.' || v_table, v_priv) THEN
        v_bad := v_bad || v_table || ' postgres missing ' || v_priv || ', ';
      END IF;
    END LOOP;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '10 failed: read-only table mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 11: identity-dependent policies target authenticated only.
--
--     These predicates already require a session, but a TO PUBLIC target also
--     evaluates them for anon. Each listed policy must exist exactly once and
--     target authenticated with no PUBLIC/anon entry. The public catalogs
--     (roles, emojis, game_question_bank) are deliberately excluded.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r        record;
  v_count  int;
  v_roles  text;
  v_bad    text := '';
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('bucket_items',        'bucket_items_partnership_access'),
      ('drive_item_reactions', 'drive_item_reactions_delete_own'),
      ('drive_item_reactions', 'drive_item_reactions_manage_own'),
      ('drive_item_reactions', 'drive_item_reactions_related_select'),
      ('drive_item_reactions', 'drive_item_reactions_update_own'),
      ('favorites',           'favorites_own'),
      ('game_answers',        'game_answers_delete_own'),
      ('game_answers',        'game_answers_manage_own'),
      ('game_answers',        'game_answers_related_select'),
      ('game_answers',        'game_answers_update_own'),
      ('user_profiles',       'profiles_insert_self'),
      ('user_profiles',       'profiles_update_self'),
      ('user_roles',          'Users can view their own roles'),
      ('users',               'users_select_self')
    ) AS t(tbl, pol)
  LOOP
    SELECT count(*) INTO v_count
    FROM pg_policies
    WHERE schemaname = 'public' AND tablename = r.tbl AND policyname = r.pol;

    IF v_count <> 1 THEN
      v_bad := v_bad || r.tbl || '/' || r.pol || ' has ' || v_count || ' policies, ';
      CONTINUE;
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM pg_policies
      WHERE schemaname = 'public' AND tablename = r.tbl AND policyname = r.pol
        AND roles::text LIKE '%authenticated%'
        AND roles::text NOT LIKE '%anon%'
        AND roles::text NOT LIKE '%public%'
    ) THEN
      SELECT roles::text INTO v_roles
      FROM pg_policies
      WHERE schemaname = 'public' AND tablename = r.tbl AND policyname = r.pol;
      v_bad := v_bad || r.tbl || '/' || r.pol || ' targets ' || v_roles || ', ';
    END IF;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '11 failed: identity-dependent policies not scoped to authenticated: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 12: backend-only tables and the notifications sequence.
--
--     39.5 revoked every direct privilege from PUBLIC, anon and authenticated.
--     service_role keeps only what its flows use, the five existing deny
--     policies are unchanged, logs_notifications has no policy at all, and
--     logs_auth_failures targets service_role only.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r        record;
  v_role   text;
  v_table  text;
  v_priv   text;
  v_count  int;
  v_bad    text := '';
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('request_nonces',       ARRAY['SELECT', 'INSERT', 'DELETE']),
      ('session_bindings',     ARRAY['SELECT', 'INSERT', 'UPDATE']),
      ('logs_api_access',      ARRAY['SELECT', 'INSERT', 'DELETE']),
      ('logs_api_errors',      ARRAY['SELECT', 'INSERT', 'DELETE']),
      ('logs_auth_failures',   ARRAY['SELECT', 'INSERT', 'DELETE']),
      ('logs_security_events', ARRAY['SELECT', 'INSERT', 'DELETE']),
      ('logs_notifications',   ARRAY['SELECT', 'INSERT', 'DELETE'])
    ) AS t(tbl, wanted)
  LOOP
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                  'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
    LOOP
      IF has_table_privilege('anon', format('public.%I', r.tbl), v_priv)
         OR has_table_privilege('authenticated', format('public.%I', r.tbl), v_priv) THEN
        v_bad := v_bad || r.tbl || ' client role still has ' || v_priv || ', ';
      END IF;

      IF v_priv = ANY (r.wanted) THEN
        IF NOT has_table_privilege('service_role', format('public.%I', r.tbl), v_priv) THEN
          v_bad := v_bad || r.tbl || ' service_role missing ' || v_priv || ', ';
        END IF;
      ELSIF has_table_privilege('service_role', format('public.%I', r.tbl), v_priv) THEN
        v_bad := v_bad || r.tbl || ' service_role unexpectedly has ' || v_priv || ', ';
      END IF;
    END LOOP;

    IF NOT has_table_privilege('postgres', format('public.%I', r.tbl), 'SELECT') THEN
      v_bad := v_bad || r.tbl || ' postgres lost access, ';
    END IF;
  END LOOP;

  -- The five pre-existing deny policies must survive the grant cleanup.
  FOREACH v_table IN ARRAY ARRAY['request_nonces', 'session_bindings', 'logs_api_access',
                                 'logs_api_errors', 'logs_security_events']
  LOOP
    SELECT count(*) INTO v_count
    FROM pg_policies
    WHERE schemaname = 'public' AND tablename = v_table
      AND cmd = 'ALL'
      AND roles::text LIKE '%authenticated%'
      AND btrim(coalesce(qual, '')) = 'false'
      AND btrim(coalesce(with_check, '')) = 'false';

    IF v_count <> 1 THEN
      v_bad := v_bad || v_table || ' deny policy count ' || v_count || ', ';
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'logs_notifications'
  ) THEN
    v_bad := v_bad || 'logs_notifications still has a policy, ';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'logs_auth_failures'
      AND policyname = 'service_role_only'
      AND roles::text LIKE '%service_role%'
      AND roles::text NOT LIKE '%anon%'
      AND roles::text NOT LIKE '%public%'
  ) THEN
    v_bad := v_bad || 'logs_auth_failures service_role_only is not service_role-only, ';
  END IF;

  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated']
  LOOP
    FOREACH v_priv IN ARRAY ARRAY['USAGE', 'SELECT', 'UPDATE']
    LOOP
      IF has_sequence_privilege(v_role, 'public.notifications_logs_id_seq', v_priv) THEN
        v_bad := v_bad || v_role || ' still has sequence ' || v_priv || ', ';
      END IF;
    END LOOP;
  END LOOP;

  IF NOT has_sequence_privilege('service_role', 'public.notifications_logs_id_seq', 'USAGE') THEN
    v_bad := v_bad || 'service_role lost sequence USAGE, ';
  END IF;
  IF has_sequence_privilege('service_role', 'public.notifications_logs_id_seq', 'SELECT')
     OR has_sequence_privilege('service_role', 'public.notifications_logs_id_seq', 'UPDATE') THEN
    v_bad := v_bad || 'service_role has more than sequence USAGE, ';
  END IF;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '12 failed: backend-only privilege mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 13: read-only client objects.
--
--     39.6 turned game_question_bank, roles, user_roles, users and the
--     security_invoker view into SELECT-only objects for clients, removed the
--     self INSERT/UPDATE policies on users, and closed users_id_seq. postgres
--     and service_role keep the full set for provisioning, triggers and the
--     backend. The Drive views are asserted separately in 13b.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r        record;
  v_role   text;
  v_priv   text;
  v_count  int;
  v_bad    text := '';
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('game_question_bank'), ('roles'), ('user_roles'), ('users'),
      ('v_active_partnership')
    ) AS t(obj)
  LOOP
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated']
    LOOP
      IF NOT has_table_privilege(v_role, format('public.%I', r.obj), 'SELECT') THEN
        v_bad := v_bad || r.obj || ' ' || v_role || ' missing SELECT, ';
      END IF;

      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                    'REFERENCES', 'TRIGGER', 'MAINTAIN']
      LOOP
        IF has_table_privilege(v_role, format('public.%I', r.obj), v_priv) THEN
          v_bad := v_bad || r.obj || ' ' || v_role || ' still has ' || v_priv || ', ';
        END IF;
      END LOOP;
    END LOOP;

    FOREACH v_role IN ARRAY ARRAY['service_role', 'postgres']
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                    'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
      LOOP
        IF NOT has_table_privilege(v_role, format('public.%I', r.obj), v_priv) THEN
          v_bad := v_bad || r.obj || ' ' || v_role || ' missing ' || v_priv || ', ';
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;

  -- users keeps only the service_role provisioning policy and self read.
  SELECT count(*) INTO v_count
  FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'users'
    AND policyname IN ('users_insert_self', 'users_update_self');

  IF v_count <> 0 THEN
    v_bad := v_bad || 'users still has a removed self-write policy, ';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'users'
      AND policyname = 'users_insert_service_role'
      AND roles::text LIKE '%service_role%'
  ) THEN
    v_bad := v_bad || 'users_insert_service_role is missing, ';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'users'
      AND policyname = 'users_select_self'
      AND roles::text LIKE '%authenticated%'
  ) THEN
    v_bad := v_bad || 'users_select_self is missing, ';
  END IF;

  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated']
  LOOP
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'UPDATE', 'USAGE']
    LOOP
      IF has_sequence_privilege(v_role, 'public.users_id_seq', v_priv) THEN
        v_bad := v_bad || v_role || ' still has users_id_seq ' || v_priv || ', ';
      END IF;
    END LOOP;
  END LOOP;

  FOREACH v_role IN ARRAY ARRAY['service_role', 'postgres']
  LOOP
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'UPDATE', 'USAGE']
    LOOP
      IF NOT has_sequence_privilege(v_role, 'public.users_id_seq', v_priv) THEN
        v_bad := v_bad || v_role || ' missing users_id_seq ' || v_priv || ', ';
      END IF;
    END LOOP;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '13 failed: read-only object privilege mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 13b: the purpose-specific Drive views (41.2) are authenticated-only SELECT
--      and security_invoker, so the view grants and drive_items RLS agree.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r       record;
  v_priv  text;
  v_bad   text := '';
BEGIN
  FOR r IN
    SELECT * FROM (VALUES ('v_drive_active_items'), ('v_drive_deleted_items')) AS t(obj)
  LOOP
    IF has_table_privilege('anon', format('public.%I', r.obj), 'SELECT') THEN
      v_bad := v_bad || r.obj || ' anon still has SELECT, ';
    END IF;
    IF NOT has_table_privilege('authenticated', format('public.%I', r.obj), 'SELECT') THEN
      v_bad := v_bad || r.obj || ' authenticated missing SELECT, ';
    END IF;
    IF NOT has_table_privilege('service_role', format('public.%I', r.obj), 'SELECT') THEN
      v_bad := v_bad || r.obj || ' service_role missing SELECT, ';
    END IF;

    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                  'REFERENCES', 'TRIGGER', 'MAINTAIN']
    LOOP
      IF has_table_privilege('authenticated', format('public.%I', r.obj), v_priv) THEN
        v_bad := v_bad || r.obj || ' authenticated has ' || v_priv || ', ';
      END IF;
      IF has_table_privilege('anon', format('public.%I', r.obj), v_priv) THEN
        v_bad := v_bad || r.obj || ' anon has ' || v_priv || ', ';
      END IF;
    END LOOP;

    IF NOT EXISTS (
      SELECT 1 FROM pg_class
      WHERE oid = format('public.%I', r.obj)::regclass
        AND 'security_invoker=true' = ANY (coalesce(reloptions, ARRAY[]::text[]))
    ) THEN
      v_bad := v_bad || r.obj || ' is not security_invoker, ';
    END IF;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '13b failed: Drive view privilege mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 14: default privileges for new objects.
--
--     postgres must not hand PUBLIC/anon/authenticated anything on new tables,
--     sequences or functions, both through the global defaults and the
--     public-schema defaults. The global function revoke is the one that cannot
--     be replaced by a schema-specific REVOKE: PostgreSQL's built-in PUBLIC
--     EXECUTE applies in every schema. service_role keeps the grants its flows
--     need in public.
--
--     supabase_admin is a Supabase-managed role: postgres cannot alter its
--     defaults (42501), and Supabase reserves its memberships. It owns no
--     objects in public because every extension lives in extensions,
--     pg_catalog or vault. Its public defaults are asserted as the documented
--     platform baseline, not as something this migration can restrict.
-- ---------------------------------------------------------------------------
CREATE SCHEMA rls_default_acl_probe;
CREATE TABLE rls_default_acl_probe.probe_table (id int);
CREATE SEQUENCE rls_default_acl_probe.probe_seq;
CREATE FUNCTION rls_default_acl_probe.probe_fn() RETURNS int LANGUAGE sql AS 'SELECT 1';

CREATE TABLE public.rls_default_acl_probe_table (id int);
CREATE SEQUENCE public.rls_default_acl_probe_seq;
CREATE FUNCTION public.rls_default_acl_probe_fn() RETURNS int LANGUAGE sql AS 'SELECT 1';

DO $$
DECLARE
  r         record;
  v_role    text;
  v_priv    text;
  v_fn      oid;
  v_pub_fn  oid;
  v_bad     text := '';
BEGIN
  -- postgres global defaults: no PUBLIC or client grants.
  IF EXISTS (
    SELECT 1
    FROM pg_default_acl d
    CROSS JOIN LATERAL aclexplode(d.defaclacl) acl
    WHERE d.defaclrole = 'postgres'::regrole
      AND d.defaclnamespace = 0
      AND (acl.grantee = 0
           OR acl.grantee = 'anon'::regrole::oid
           OR acl.grantee = 'authenticated'::regrole::oid)
  ) THEN
    v_bad := v_bad || 'postgres global default still grants a client role, ';
  END IF;

  -- postgres public defaults: no PUBLIC or client grants.
  IF EXISTS (
    SELECT 1
    FROM pg_default_acl d
    CROSS JOIN LATERAL aclexplode(d.defaclacl) acl
    WHERE d.defaclrole = 'postgres'::regrole
      AND d.defaclnamespace = 'public'::regnamespace
      AND d.defaclobjtype IN ('r', 'S', 'f')
      AND (acl.grantee = 0
           OR acl.grantee = 'anon'::regrole::oid
           OR acl.grantee = 'authenticated'::regrole::oid)
  ) THEN
    v_bad := v_bad || 'postgres public default still grants a client role, ';
  END IF;

  -- Effective global defaults: objects created in a fresh schema.
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated']
  LOOP
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                  'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
    LOOP
      IF has_table_privilege(v_role, 'rls_default_acl_probe.probe_table', v_priv) THEN
        v_bad := v_bad || v_role || ' inherited new-table ' || v_priv || ', ';
      END IF;
    END LOOP;

    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'UPDATE', 'USAGE']
    LOOP
      IF has_sequence_privilege(v_role, 'rls_default_acl_probe.probe_seq', v_priv) THEN
        v_bad := v_bad || v_role || ' inherited new-sequence ' || v_priv || ', ';
      END IF;
    END LOOP;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM pg_class c
    CROSS JOIN LATERAL aclexplode(coalesce(
      c.relacl,
      acldefault((CASE WHEN c.relkind = 'S' THEN 'S' ELSE 'r' END)::"char", c.relowner)
    )) acl
    WHERE c.oid IN ('rls_default_acl_probe.probe_table'::regclass,
                    'rls_default_acl_probe.probe_seq'::regclass)
      AND acl.grantee = 0
  ) THEN
    v_bad := v_bad || 'PUBLIC inherited a new table/sequence grant, ';
  END IF;

  SELECT p.oid INTO v_fn
  FROM pg_proc p
  WHERE p.pronamespace = 'rls_default_acl_probe'::regnamespace
    AND p.proname = 'probe_fn';

  IF has_function_privilege('anon', v_fn, 'EXECUTE')
     OR has_function_privilege('authenticated', v_fn, 'EXECUTE') THEN
    v_bad := v_bad || 'a client role inherited new-function EXECUTE, ';
  END IF;

  -- Effective public defaults: the same, for objects in public, plus the
  -- service_role grants the backend relies on.
  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
  LOOP
    IF NOT has_table_privilege('service_role',
                               'public.rls_default_acl_probe_table', v_priv) THEN
      v_bad := v_bad || 'service_role missing new-table ' || v_priv || ', ';
    END IF;
  END LOOP;

  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'UPDATE', 'USAGE']
  LOOP
    IF NOT has_sequence_privilege('service_role',
                                  'public.rls_default_acl_probe_seq', v_priv) THEN
      v_bad := v_bad || 'service_role missing new-sequence ' || v_priv || ', ';
    END IF;
  END LOOP;

  SELECT p.oid INTO v_pub_fn
  FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace
    AND p.proname = 'rls_default_acl_probe_fn';

  IF NOT has_function_privilege('service_role', v_pub_fn, 'EXECUTE') THEN
    v_bad := v_bad || 'service_role missing new-function EXECUTE, ';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_proc p
    CROSS JOIN LATERAL aclexplode(coalesce(
      p.proacl,
      acldefault('f'::"char", p.proowner)
    )) acl
    WHERE p.oid IN (v_fn, v_pub_fn)
      AND acl.grantee = 0
      AND acl.privilege_type = 'EXECUTE'
  ) THEN
    v_bad := v_bad || 'PUBLIC can execute a new function, ';
  END IF;

  -- supabase_admin baseline: platform-managed, not restricted by this schema.
  IF (SELECT count(*)
      FROM pg_default_acl
      WHERE defaclrole = 'supabase_admin'::regrole
        AND defaclnamespace = 'public'::regnamespace
        AND defaclobjtype IN ('r', 'S', 'f')) <> 3 THEN
    v_bad := v_bad || 'supabase_admin public baseline rows changed, ';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_default_acl
    WHERE defaclrole = 'supabase_admin'::regrole
      AND defaclnamespace = 0
  ) THEN
    v_bad := v_bad || 'supabase_admin gained a global default, ';
  END IF;

  FOR r IN
    SELECT defaclobjtype, defaclacl
    FROM pg_default_acl
    WHERE defaclrole = 'supabase_admin'::regrole
      AND defaclnamespace = 'public'::regnamespace
  LOOP
    IF NOT EXISTS (SELECT 1 FROM aclexplode(r.defaclacl) a
                   WHERE a.grantee = 'anon'::regrole::oid)
       OR NOT EXISTS (SELECT 1 FROM aclexplode(r.defaclacl) a
                      WHERE a.grantee = 'authenticated'::regrole::oid)
       OR NOT EXISTS (SELECT 1 FROM aclexplode(r.defaclacl) a
                      WHERE a.grantee = 'service_role'::regrole::oid) THEN
      v_bad := v_bad || 'supabase_admin baseline changed for ' ||
        r.defaclobjtype || ', ';
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM pg_class c
    WHERE c.relnamespace = 'public'::regnamespace
      AND c.relowner = 'supabase_admin'::regrole
      AND c.relkind IN ('r', 'p', 'v', 'm', 'f', 'S')
    UNION ALL
    SELECT 1
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.proowner = 'supabase_admin'::regrole
  ) THEN
    v_bad := v_bad || 'supabase_admin owns objects in public, ';
  END IF;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '14 failed: default privilege mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 15: the tables clients still write to keep only the DML their policies use.
--
--     These are the tables where RLS, not the grant layer, is the control:
--     authenticated keeps the DML its policies expose (partnerships has no
--     INSERT policy, user_profiles no DELETE policy, so those grants are not
--     required). user_profiles and partnerships revoke table-level UPDATE and
--     grant only the necessary columns to authenticated, so the onboarding
--     timestamps are never client-writable. anon keeps SELECT because its read
--     path is RLS-filtered, not privilege-denied, and holds no UPDATE. None of
--     the client roles may hold TRUNCATE, REFERENCES, TRIGGER or MAINTAIN:
--     TRUNCATE bypasses RLS entirely, and none of the four is used by any
--     client flow. service_role/postgres keep the full set for the backend,
--     triggers and migrations.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  r       record;
  v_role  text;
  v_priv  text;
  v_bad   text := '';
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('bucket_items',         ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']),
      ('drive_item_reactions', ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']),
      ('favorites',            ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']),
      ('game_answers',         ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']),
      ('user_profiles',        ARRAY['SELECT', 'INSERT']),
      ('partnerships',         ARRAY['SELECT', 'DELETE'])
    ) AS t(tbl, wanted)
  LOOP
    FOREACH v_priv IN ARRAY r.wanted::text[]
    LOOP
      IF NOT has_table_privilege('authenticated',
                                 format('public.%I', r.tbl), v_priv) THEN
        v_bad := v_bad || r.tbl || ' authenticated missing ' || v_priv || ', ';
      END IF;
    END LOOP;

    IF NOT has_table_privilege('anon', format('public.%I', r.tbl), 'SELECT') THEN
      v_bad := v_bad || r.tbl || ' anon lost its RLS-filtered SELECT, ';
    END IF;

    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated']
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
      LOOP
        IF has_table_privilege(v_role, format('public.%I', r.tbl), v_priv) THEN
          v_bad := v_bad || r.tbl || ' ' || v_role || ' still has ' || v_priv || ', ';
        END IF;
      END LOOP;
    END LOOP;

    FOREACH v_role IN ARRAY ARRAY['service_role', 'postgres']
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE',
                                    'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']
      LOOP
        IF NOT has_table_privilege(v_role, format('public.%I', r.tbl), v_priv) THEN
          v_bad := v_bad || r.tbl || ' ' || v_role || ' missing ' || v_priv || ', ';
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '15 failed: client-writable privilege mismatch: %', v_bad;
  END IF;
END $$;

-- 15b: column-level UPDATE grants keep onboarding timestamps closed to clients.
DO $$
DECLARE
  v_col text;
  v_bad text := '';
BEGIN
  FOREACH v_col IN ARRAY ARRAY['display_name', 'profile_pic_url']
  LOOP
    IF NOT has_column_privilege('authenticated', 'public.user_profiles', v_col, 'UPDATE') THEN
      v_bad := v_bad || 'user_profiles authenticated missing column UPDATE ' || v_col || ', ';
    END IF;
  END LOOP;

  FOREACH v_col IN ARRAY ARRAY['status', 'anniversary_date', 'couple_emojis',
                               'cancel_requested_by', 'cancel_expires_at',
                               'cancel_declined_at']
  LOOP
    IF NOT has_column_privilege('authenticated', 'public.partnerships', v_col, 'UPDATE') THEN
      v_bad := v_bad || 'partnerships authenticated missing column UPDATE ' || v_col || ', ';
    END IF;
  END LOOP;

  IF has_column_privilege('authenticated', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE')
     OR has_column_privilege('anon', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE')
     OR has_column_privilege('anon', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR has_column_privilege('anon', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE') THEN
    v_bad := v_bad || 'a client role can UPDATE an onboarding timestamp, ';
  END IF;

  IF has_column_privilege('anon', 'public.user_profiles', 'display_name', 'UPDATE')
     OR has_column_privilege('anon', 'public.partnerships', 'status', 'UPDATE') THEN
    v_bad := v_bad || 'anon still holds a column UPDATE grant, ';
  END IF;

  IF NOT has_column_privilege('service_role', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE')
     OR NOT has_column_privilege('service_role', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR NOT has_column_privilege('service_role', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE')
     OR NOT has_column_privilege('postgres', 'public.user_profiles', 'profile_onboarding_completed_at', 'UPDATE')
     OR NOT has_column_privilege('postgres', 'public.partnerships', 'couple_onboarding_user_1_completed_at', 'UPDATE')
     OR NOT has_column_privilege('postgres', 'public.partnerships', 'couple_onboarding_user_2_completed_at', 'UPDATE') THEN
    v_bad := v_bad || 'privileged roles lost onboarding timestamp UPDATE, ';
  END IF;

  IF v_bad <> '' THEN
    RAISE EXCEPTION '15 failed: column-scoped UPDATE grant mismatch: %', v_bad;
  END IF;
END $$;

DROP FUNCTION public.rls_default_acl_probe_fn();
DROP SEQUENCE public.rls_default_acl_probe_seq;
DROP TABLE public.rls_default_acl_probe_table;
DROP SCHEMA rls_default_acl_probe CASCADE;

ROLLBACK;

SELECT 'rls-policy-matrix: passed (1 RLS enabled everywhere, 2 no policy-less tables, 3 every FOR ALL has WITH CHECK, 4 public catalogs allowlisted, 5 anon policies identity-gated, 6 service_role bypass, 7 partnerships DELETE is pending-only, 8 user_devices backend-only, 9 drive_items read-only, 10 game_questions/missyou/moods/emojis read-only, 11 identity policies authenticated-only, 12 backend-only tables and sequence closed to clients, 13 read-only tables/views/sequence, 13b Drive views authenticated-only and security_invoker, 14 restrictive postgres defaults and platform supabase_admin baseline, 15 client-writable tables keep DML only with column-scoped UPDATE)' AS result;