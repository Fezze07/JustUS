-- =============================================================================
-- drive_items.created_at NOT NULL DEFAULT now() (finding 42.18)
-- =============================================================================
-- Run against the Supabase database (psql, Supabase MCP execute_sql, or the
-- SQL editor as `postgres`). Everything runs inside a transaction that is
-- ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/drive_items_created_at_not_null.test.sql
--
-- The Timeline groups items by creation date, so every Drive item needs a
-- non-null created_at. The column default fills omitted inserts; an explicit
-- NULL is rejected by the NOT NULL constraint.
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
-- A: created_at is NOT NULL with DEFAULT now().
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_is_nullable text;
  v_default     text;
BEGIN
  SELECT is_nullable, column_default
  INTO v_is_nullable, v_default
  FROM information_schema.columns
  WHERE table_schema = 'public'
    AND table_name = 'drive_items'
    AND column_name = 'created_at';

  IF v_is_nullable IS DISTINCT FROM 'NO' THEN
    RAISE EXCEPTION 'A failed: drive_items.created_at is_nullable=%, expected NO',
      coalesce(v_is_nullable, 'missing column');
  END IF;

  IF v_default IS DISTINCT FROM 'now()' THEN
    RAISE EXCEPTION 'A failed: drive_items.created_at default is %, expected now()',
      coalesce(v_default, 'no default');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- B: omitting created_at receives a non-null timestamp; explicit NULL fails
--    with 23502 (not_null_violation). Both roles are removed by the rollback.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_created_at timestamp with time zone;
  v_state      text;
BEGIN
  INSERT INTO public.drive_items (type, name)
  VALUES ('image', 'uploads/9018/default-created-at.jpg')
  RETURNING created_at INTO v_created_at;

  IF v_created_at IS NULL THEN
    RAISE EXCEPTION 'B failed: insert omitting created_at produced NULL';
  END IF;

  v_state := pg_temp.rls_try(
    'INSERT INTO public.drive_items (type, name, created_at) VALUES (''image'', ''uploads/9018/null-created-at.jpg'', NULL)');

  IF v_state IS DISTINCT FROM '23502' THEN
    RAISE EXCEPTION 'B failed: explicit NULL created_at gave %, expected 23502 (not_null_violation)',
      coalesce(v_state, 'no error (the NULL was allowed)');
  END IF;
END $$;

ROLLBACK;

SELECT 'drive-items-created-at-not-null: passed (A NOT NULL DEFAULT now(), B default filled, explicit NULL rejected at 23502)' AS result;
