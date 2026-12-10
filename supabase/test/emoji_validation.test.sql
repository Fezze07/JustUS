-- =============================================================================
-- Emoji catalog validation (covers audit finding 38.9)
-- =============================================================================
-- Run against the Supabase database (needs `psql`, Supabase MCP `execute_sql`,
-- or the SQL editor as `postgres`). Everything runs inside a transaction that
-- is ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/emoji_validation.test.sql
--
-- Any failed assertion raises an exception and aborts the script.
-- =============================================================================

BEGIN;

CREATE FUNCTION pg_temp.emoji_try(p_sql text)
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

GRANT EXECUTE ON FUNCTION pg_temp.emoji_try(text) TO PUBLIC;

-- ---------------------------------------------------------------------------
-- A. the validator accepts one emoji grapheme, including compound sequences
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_valid text[] := ARRAY[
    '😀',
    '❤️',
    '👍🏽',
    '🇮🇹',
    '👨‍👩‍👧‍👦',
    '👩🏽‍🚀',
    '1️⃣',
    '©️',
    '🏴󠁧󠁢󠁳󠁣󠁴󠁿'
  ];
  v_invalid text[] := ARRAY[
    '',
    ' ',
    'hello',
    '1',
    '#',
    '😀😀',
    '❤️❤️',
    '🇮🇹🇫🇷',
    'a😀',
    '😀a'
  ];
  v_value text;
BEGIN
  FOREACH v_value IN ARRAY v_valid LOOP
    IF public.emoji_is_valid(v_value) IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'A failed: valid emoji % rejected', v_value;
    END IF;
  END LOOP;

  FOREACH v_value IN ARRAY v_invalid LOOP
    IF public.emoji_is_valid(v_value) IS DISTINCT FROM false THEN
      RAISE EXCEPTION 'A failed: invalid emoji % accepted', v_value;
    END IF;
  END LOOP;

  IF public.emoji_is_valid(NULL) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'A failed: NULL accepted';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- B. the shared RPC accepts compound emojis, resolves duplicates and rejects
--    invalid input before touching the catalog
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"role":"authenticated"}';

DO $$
DECLARE
  v_first bigint;
  v_second bigint;
  v_rows int;
  v_state text;
BEGIN
  v_first := public.emoji_get_or_create('👩🏽‍🚀');
  v_second := public.emoji_get_or_create('👩🏽‍🚀');

  IF v_first IS NULL OR v_second IS DISTINCT FROM v_first THEN
    RAISE EXCEPTION 'B failed: duplicate compound emoji did not resolve to one id';
  END IF;

  SELECT count(*) INTO v_rows FROM public.emojis WHERE emoji_char = '👩🏽‍🚀';
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'B failed: expected 1 catalog row, found %', v_rows;
  END IF;

  v_state := pg_temp.emoji_try($q$SELECT public.emoji_get_or_create('plain text')$q$);
  IF v_state IS DISTINCT FROM '22023' THEN
    RAISE EXCEPTION 'B failed: invalid RPC emoji gave %, expected 22023',
      coalesce(v_state, 'no error (the RPC accepted it)');
  END IF;

  v_state := pg_temp.emoji_try($q$SELECT public.emoji_get_or_create('')$q$);
  IF v_state IS DISTINCT FROM '22023' THEN
    RAISE EXCEPTION 'B failed: empty RPC emoji gave %, expected 22023',
      coalesce(v_state, 'no error (the RPC accepted it)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- C. direct authenticated writes are denied (todo 39.3); the catalog is
--    writable only through the SECURITY DEFINER RPC, so its CHECK constraint
--    still guards every row.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_state text;
BEGIN
  v_state := pg_temp.emoji_try($q$
    INSERT INTO public.emojis (emoji_char) VALUES ('🫠')
  $q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: direct insert gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;

  v_state := pg_temp.emoji_try($q$
    UPDATE public.emojis SET emoji_char = '🫠'
  $q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: direct update gave %, expected 42501',
      coalesce(v_state, 'no error (the update was allowed)');
  END IF;

  v_state := pg_temp.emoji_try($q$DELETE FROM public.emojis$q$);
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'C failed: direct delete gave %, expected 42501',
      coalesce(v_state, 'no error (the delete was allowed)');
  END IF;
END $$;

ROLLBACK;

SELECT 'emoji-validation: passed (validator, compound/flag/keycap/ZWJ sequences, RPC duplicate resolution, RPC rejection, direct writes denied)' AS result;
