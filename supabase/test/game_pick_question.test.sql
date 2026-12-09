-- =============================================================================
-- game_pick_question: one-row catalogue selection, no question code repeats
-- =============================================================================
-- Run against the Supabase database (needs `psql`, Supabase MCP `execute_sql`,
-- or the SQL editor as `postgres`). Everything runs inside a transaction that
-- is ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/game_pick_question.test.sql
--
-- Any failed assertion raises an exception and aborts the script.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- Fixtures (inserted as superuser, which bypasses RLS)
--   990001/990002 accepted partnership 990001
--   990003 is not a member of 990001
--   Locale zz-pick-en: pick_en_played (played), pick_en_new (unplayed)
--   Locale zz-pick-it: pick_it_new (unplayed)
--   pick_shared exists in zz-pick-shared-en and zz-pick-shared-it (played)
--   Locale zz-pick-shared-it also has pick_shared_new (unplayed)
-- Played rows use status = 'both_answered' so the partial unique index
-- (one active question per partnership) stays satisfied.
-- The zz-pick-* locales keep the assertions independent of the real catalogue.
-- ---------------------------------------------------------------------------
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000990001', 'game-pick-a@test.local'),
  ('00000000-0000-0000-0000-000000990002', 'game-pick-b@test.local'),
  ('00000000-0000-0000-0000-000000990003', 'game-pick-c@test.local');

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000990001',
  '00000000-0000-0000-0000-000000990002',
  '00000000-0000-0000-0000-000000990003'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (990001, '00000000-0000-0000-0000-000000990001', 'game-pick-a@test.local'),
  (990002, '00000000-0000-0000-0000-000000990002', 'game-pick-b@test.local'),
  (990003, '00000000-0000-0000-0000-000000990003', 'game-pick-c@test.local');

INSERT INTO public.partnerships (id, user_id_1, user_id_2, status) VALUES
  (990001, 990001, 990002, 'accepted');

INSERT INTO public.game_question_bank (question_code, locale, text) VALUES
  ('pick_en_played',  'zz-pick-en', 'Played English'),
  ('pick_en_new',     'zz-pick-en', 'New English'),
  ('pick_it_new',     'zz-pick-it', 'New Italian'),
  ('pick_shared',     'zz-pick-shared-en', 'Shared English'),
  ('pick_shared',     'zz-pick-shared-it', 'Shared Italian'),
  ('pick_shared_new', 'zz-pick-shared-it', 'New shared Italian');

INSERT INTO public.game_questions
  (partnership_id, question_code, status, user_id_a, user_id_b)
VALUES
  (990001, 'pick_en_played', 'both_answered', 990001, 990002),
  (990001, 'pick_shared', 'both_answered', 990001, 990002);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000990001","role":"authenticated"}';

DO $$
DECLARE
  v_item public.game_question_bank;
BEGIN
  -- A: an unplayed code in the preferred locale wins over the played one.
  v_item := public.game_pick_question(990001, ARRAY['zz-pick-en', 'zz-pick-it']);
  IF v_item.question_code IS DISTINCT FROM 'pick_en_new' THEN
    RAISE EXCEPTION 'A failed: expected pick_en_new, got %', v_item.question_code;
  END IF;

  -- B: a locale with no rows is skipped in favour of the next one.
  v_item := public.game_pick_question(990001, ARRAY['zz-pick-missing', 'zz-pick-it']);
  IF v_item.question_code IS DISTINCT FROM 'pick_it_new' THEN
    RAISE EXCEPTION 'B failed: expected pick_it_new, got %', v_item.question_code;
  END IF;
END $$;

-- C fixture: mark pick_en_new played (backend write; clients cannot insert).
RESET ROLE;
INSERT INTO public.game_questions
  (partnership_id, question_code, status, user_id_a, user_id_b)
VALUES
  (990001, 'pick_en_new', 'both_answered', 990001, 990002);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_item public.game_question_bank;
BEGIN
  -- C: exhausting the preferred locale falls through to an unused question in
  -- the next locale instead of replaying a played English row.
  v_item := public.game_pick_question(990001, ARRAY['zz-pick-en', 'zz-pick-it']);
  IF v_item.question_code IS DISTINCT FROM 'pick_it_new' THEN
    RAISE EXCEPTION 'C failed: expected pick_it_new, got %', v_item.question_code;
  END IF;

  -- E: a code played under one locale is excluded from every locale that
  -- carries the same code; only the genuinely unused row remains.
  v_item := public.game_pick_question(
    990001, ARRAY['zz-pick-shared-en', 'zz-pick-shared-it']);
  IF v_item.question_code IS DISTINCT FROM 'pick_shared_new' THEN
    RAISE EXCEPTION 'E failed: expected pick_shared_new, got %', v_item.question_code;
  END IF;
END $$;

-- D fixture: mark pick_it_new played.
RESET ROLE;
INSERT INTO public.game_questions
  (partnership_id, question_code, status, user_id_a, user_id_b)
VALUES
  (990001, 'pick_it_new', 'both_answered', 990001, 990002);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_item public.game_question_bank;
BEGIN
  -- D: once every available code is used, the function returns NULL.
  v_item := public.game_pick_question(990001, ARRAY['zz-pick-en', 'zz-pick-it']);
  IF v_item.question_code IS NOT NULL THEN
    RAISE EXCEPTION 'D failed: expected no row, got %', v_item.question_code;
  END IF;

  -- F: no catalogue row in any chained locale returns NULL.
  v_item := public.game_pick_question(990001, ARRAY['zz-pick-empty']);
  IF v_item.question_code IS NOT NULL THEN
    RAISE EXCEPTION 'F failed: expected no row, got %', v_item.question_code;
  END IF;
END $$;

RESET ROLE;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000990003","role":"authenticated"}';
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_item public.game_question_bank;
BEGIN
  -- G: a user outside the partnership gets no row.
  v_item := public.game_pick_question(990001, ARRAY['zz-pick-en', 'zz-pick-it']);
  IF v_item.question_code IS NOT NULL THEN
    RAISE EXCEPTION 'G failed: a non-member picked %', v_item.question_code;
  END IF;
END $$;

ROLLBACK;

SELECT 'game-pick-question: passed (unplayed first, locale fallback, no replay, cross-locale exclusion, exhausted null, non-member null)' AS result;
