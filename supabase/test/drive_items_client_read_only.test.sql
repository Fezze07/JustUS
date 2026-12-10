-- =============================================================================
-- drive_items is read-only for clients; the backend owns every write
-- (covers todo 39.2: direct writes bypass the media workflow and R2 cleanup)
-- =============================================================================
-- Run against the Supabase database (needs `psql`, Supabase MCP `execute_sql`,
-- or the SQL editor as `postgres`). Everything runs inside a transaction that
-- is ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/drive_items_client_read_only.test.sql
--
-- Any failed assertion raises an exception and aborts the script.
--
-- Authenticated clients must still read their accepted partnership's rows, so
-- upload completion can be reflected by Realtime and the incremental sync
-- cursor. Every direct write is denied at the privilege layer; uploads and
-- deletions stay on the signed backend routes, which use service_role.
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
--   9301 alice <-> 9302 bob   : 9301 accepted partnership
--   9301 alice <-> 9303 carol : 9302 pending partnership
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000301', 'alice@drive-readonly-test.local'),
  ('00000000-0000-0000-0000-000000000302', 'bob@drive-readonly-test.local'),
  ('00000000-0000-0000-0000-000000000303', 'carol@drive-readonly-test.local');

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000301',
  '00000000-0000-0000-0000-000000000302',
  '00000000-0000-0000-0000-000000000303'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (9301, '00000000-0000-0000-0000-000000000301', 'alice@drive-readonly-test.local'),
  (9302, '00000000-0000-0000-0000-000000000302', 'bob@drive-readonly-test.local'),
  (9303, '00000000-0000-0000-0000-000000000303', 'carol@drive-readonly-test.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9301, 'Alice', 'DRD001'),
  (9302, 'Bob',   'DRD002'),
  (9303, 'Carol', 'DRD003');

INSERT INTO public.partnerships (id, user_id_1, user_id_2, status) VALUES
  (9301, 9301, 9302, 'accepted'),
  (9302, 9301, 9303, 'pending');

INSERT INTO public.drive_items (id, type, name, partnership_id, created_at, updated_at) VALUES
  (9310, 'image', 'read-only-accepted.png', 9301,
   '2020-01-01T00:00:00Z'::timestamptz, '2020-01-01T00:00:00Z'::timestamptz),
  (9311, 'image', 'read-only-pending.png',  9302,
   '2020-01-01T00:00:00Z'::timestamptz, '2020-01-01T00:00:00Z'::timestamptz);

INSERT INTO public.emojis (emoji_char) VALUES ('🦄'), ('🐙')
ON CONFLICT (emoji_char) DO NOTHING;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.drive_items WHERE id IN (9310, 9311)) <> 2 THEN
    RAISE EXCEPTION 'fixture failed: drive_items incomplete';
  END IF;
  IF (SELECT status FROM public.partnerships WHERE id = 9301) IS DISTINCT FROM 'accepted'
     OR (SELECT status FROM public.partnerships WHERE id = 9302) IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'fixture failed: partnership statuses are not as intended';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- A: catalog shape. One SELECT policy for authenticated; no client write
--    privileges; service_role/postgres keep the full set.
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
  WHERE schemaname = 'public' AND tablename = 'drive_items';

  IF v_policies <> 1 THEN
    RAISE EXCEPTION 'A failed: expected 1 policy on drive_items, found %', v_policies;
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
    RAISE EXCEPTION 'A failed: unexpected drive_items policy shape: % / % / % / %',
      v_policy.policyname, v_policy.cmd, v_policy.roles, v_policy.qual;
  END IF;

  IF NOT has_table_privilege('authenticated', 'public.drive_items', 'SELECT') THEN
    v_bad := v_bad || 'authenticated missing SELECT, ';
  END IF;

  FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']
  LOOP
    IF has_table_privilege('authenticated', 'public.drive_items', v_priv)
       OR has_table_privilege('anon', 'public.drive_items', v_priv) THEN
      v_bad := v_bad || 'client role still has ' || v_priv || ', ';
    END IF;
  END LOOP;

  IF has_table_privilege('anon', 'public.drive_items', 'SELECT') THEN
    v_bad := v_bad || 'anon still has SELECT, ';
  END IF;

  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']
  LOOP
    IF NOT has_table_privilege('service_role', 'public.drive_items', v_priv) THEN
      v_bad := v_bad || 'service_role missing ' || v_priv || ', ';
    END IF;

    IF NOT has_table_privilege('postgres', 'public.drive_items', v_priv) THEN
      v_bad := v_bad || 'postgres missing ' || v_priv || ', ';
    END IF;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION 'A failed: drive_items privilege mismatch: %', v_bad;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- B: authenticated reads only the accepted partnership and cannot write.
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000301"}';

DO $$
DECLARE
  v_state text;
BEGIN
  IF (SELECT count(*) FROM public.drive_items WHERE id IN (9310, 9311)) <> 1 THEN
    RAISE EXCEPTION 'B failed: drive_items visibility != 1 (pending row leaked or accepted row hidden)';
  END IF;
  IF (SELECT count(*) FROM public.drive_items WHERE id = 9310) <> 1 THEN
    RAISE EXCEPTION 'B failed: the accepted drive row is not readable';
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.drive_items (id, type, name, partnership_id)
    VALUES (9312, 'image', 'client-insert.png', 9301)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: authenticated insert into drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    UPDATE public.drive_items SET name = 'client-edit.png' WHERE id = 9310$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: authenticated update on drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    DELETE FROM public.drive_items WHERE id = 9310$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'B failed: authenticated delete on drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;

  IF (SELECT name FROM public.drive_items WHERE id = 9310) IS DISTINCT FROM 'read-only-accepted.png' THEN
    RAISE EXCEPTION 'B failed: a denied update still changed the row';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- C: reactions still move the drive sync cursor. The trigger update runs
--    through SECURITY DEFINER, so it keeps working without a client UPDATE
--    privilege. The parent is re-seeded at a pre-2020 baseline before each
--    path because now() is transaction-stable.
-- ---------------------------------------------------------------------------
RESET ROLE;
ALTER TABLE public.drive_items DISABLE TRIGGER set_public_drive_items_updated_at;
UPDATE public.drive_items
   SET updated_at = '2020-01-01T00:00:00Z'::timestamptz
 WHERE id = 9310;
ALTER TABLE public.drive_items ENABLE TRIGGER set_public_drive_items_updated_at;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000301"}';

DO $$
DECLARE
  v_updated timestamptz;
BEGIN
  INSERT INTO public.drive_item_reactions (user_id, item_id, emoji_id)
  VALUES (9301, 9310, (SELECT id FROM public.emojis WHERE emoji_char = '🦄'));

  SELECT updated_at INTO v_updated FROM public.drive_items WHERE id = 9310;
  IF v_updated IS NULL OR v_updated <= '2020-01-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'C failed: the inserted reaction left drive_items.updated_at at %', v_updated;
  END IF;
END $$;

RESET ROLE;
ALTER TABLE public.drive_items DISABLE TRIGGER set_public_drive_items_updated_at;
UPDATE public.drive_items
   SET updated_at = '2020-01-01T00:00:00Z'::timestamptz
 WHERE id = 9310;
ALTER TABLE public.drive_items ENABLE TRIGGER set_public_drive_items_updated_at;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000301"}';

DO $$
DECLARE
  v_updated timestamptz;
BEGIN
  UPDATE public.drive_item_reactions
     SET emoji_id = (SELECT id FROM public.emojis WHERE emoji_char = '🐙')
   WHERE user_id = 9301 AND item_id = 9310;

  SELECT updated_at INTO v_updated FROM public.drive_items WHERE id = 9310;
  IF v_updated IS NULL OR v_updated <= '2020-01-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'C failed: the changed reaction left drive_items.updated_at at %', v_updated;
  END IF;
END $$;

RESET ROLE;
ALTER TABLE public.drive_items DISABLE TRIGGER set_public_drive_items_updated_at;
UPDATE public.drive_items
   SET updated_at = '2020-01-01T00:00:00Z'::timestamptz
 WHERE id = 9310;
ALTER TABLE public.drive_items ENABLE TRIGGER set_public_drive_items_updated_at;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000301"}';

DO $$
DECLARE
  v_updated timestamptz;
BEGIN
  DELETE FROM public.drive_item_reactions
   WHERE user_id = 9301 AND item_id = 9310;

  SELECT updated_at INTO v_updated FROM public.drive_items WHERE id = 9310;
  IF v_updated IS NULL OR v_updated <= '2020-01-01T00:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'C failed: the deleted reaction left drive_items.updated_at at %', v_updated;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- D: anon reaches drive_items through no operation.
-- ---------------------------------------------------------------------------
RESET ROLE;
RESET request.jwt.claims;
SET LOCAL ROLE anon;

DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.rls_try($q$SELECT count(*) FROM public.drive_items$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon select from drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    INSERT INTO public.drive_items (id, type, name, partnership_id)
    VALUES (9313, 'image', 'anon-insert.png', 9301)$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon insert into drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    UPDATE public.drive_items SET name = 'anon-edit.png' WHERE id = 9310$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon update on drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  v_state := pg_temp.rls_try($q$
    DELETE FROM public.drive_items WHERE id = 9310$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'D failed: anon delete on drive_items gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- E: service_role keeps the write path used by upload completion and delete.
-- ---------------------------------------------------------------------------
RESET ROLE;
SET LOCAL ROLE service_role;

DO $$
DECLARE
  v_rows int;
BEGIN
  IF (SELECT count(*) FROM public.drive_items WHERE id IN (9310, 9311)) <> 2 THEN
    RAISE EXCEPTION 'E failed: service_role lost drive_items access';
  END IF;

  INSERT INTO public.drive_items (id, type, name, partnership_id)
  VALUES (9314, 'image', 'service-insert.png', 9302);
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'E failed: service_role insert matched % row(s)', v_rows;
  END IF;

  UPDATE public.drive_items SET name = 'service-edit.png' WHERE id = 9314;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'E failed: service_role update matched % row(s)', v_rows;
  END IF;

  DELETE FROM public.drive_items WHERE id = 9314;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'E failed: service_role delete matched % row(s)', v_rows;
  END IF;
END $$;

ROLLBACK;

SELECT 'drive-items-client-read-only: passed (A catalog shape, B authenticated read-only, C reaction trigger cursor, D anon denied, E service_role writes)' AS result;
