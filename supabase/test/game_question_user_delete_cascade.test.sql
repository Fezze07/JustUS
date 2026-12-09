-- =============================================================================
-- game_questions participant deletion cascade (covers audit finding 38.11)
-- =============================================================================
-- Run against the Supabase database (needs `psql`, Supabase MCP `execute_sql`,
-- or the SQL editor as `postgres`). Everything runs inside a transaction that
-- is ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/game_question_user_delete_cascade.test.sql
--
-- Any failed assertion raises an exception and aborts the script.
-- =============================================================================

BEGIN;

INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000980201', 'game-delete-a@test.local'),
  ('00000000-0000-0000-0000-000000980202', 'game-delete-b@test.local'),
  ('00000000-0000-0000-0000-000000980203', 'game-delete-c@test.local'),
  ('00000000-0000-0000-0000-000000980204', 'game-delete-d@test.local');

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000980201',
  '00000000-0000-0000-0000-000000980202',
  '00000000-0000-0000-0000-000000980203',
  '00000000-0000-0000-0000-000000980204'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (980201, '00000000-0000-0000-0000-000000980201', 'game-delete-a@test.local'),
  (980202, '00000000-0000-0000-0000-000000980202', 'game-delete-b@test.local'),
  (980203, '00000000-0000-0000-0000-000000980203', 'game-delete-c@test.local'),
  (980204, '00000000-0000-0000-0000-000000980204', 'game-delete-d@test.local');

INSERT INTO public.partnerships (id, user_id_1, user_id_2, status) VALUES
  (980201, 980201, 980202, 'accepted'),
  (980202, 980203, 980204, 'accepted');

INSERT INTO public.game_questions (id, partnership_id, question_code, status, user_id_a, user_id_b) VALUES
  (980201, 980201, 'delete-cascade-en', 'pending', 980201, 980202),
  (980202, 980202, 'delete-cascade-en', 'pending', 980203, 980204);

INSERT INTO public.game_answers (game_id, user_id, selected_option) VALUES
  (980201, 980201, 1),
  (980201, 980202, 2),
  (980202, 980203, 1),
  (980202, 980204, 2);

-- Pre-flight: the test must actually exercise both direct FKs.
DO $$
BEGIN
  IF (SELECT user_id_a FROM public.game_questions WHERE id = 980201) IS DISTINCT FROM 980201
     OR (SELECT user_id_b FROM public.game_questions WHERE id = 980202) IS DISTINCT FROM 980204 THEN
    RAISE EXCEPTION 'pre-flight failed: unexpected participant columns';
  END IF;

  IF (SELECT count(*) FROM public.game_answers WHERE game_id IN (980201, 980202)) <> 4 THEN
    RAISE EXCEPTION 'pre-flight failed: expected 4 answers';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- A. deleting the user_id_a participant removes their couple's game data
-- ---------------------------------------------------------------------------
DELETE FROM auth.users WHERE id = '00000000-0000-0000-0000-000000980201';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.users WHERE id = 980201) THEN
    RAISE EXCEPTION 'A failed: public.users 980201 outlived auth.users delete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = 980202) THEN
    RAISE EXCEPTION 'A failed: the partner user was deleted too';
  END IF;
  IF EXISTS (SELECT 1 FROM public.partnerships WHERE id = 980201) THEN
    RAISE EXCEPTION 'A failed: partnership 980201 outlived the user delete';
  END IF;
  IF EXISTS (SELECT 1 FROM public.game_questions WHERE id = 980201) THEN
    RAISE EXCEPTION 'A failed: game question 980201 outlived the user delete';
  END IF;
  IF EXISTS (SELECT 1 FROM public.game_answers WHERE game_id = 980201) THEN
    RAISE EXCEPTION 'A failed: answers for game 980201 outlived the user delete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_questions WHERE id = 980202)
     OR (SELECT count(*) FROM public.game_answers WHERE game_id = 980202) <> 2 THEN
    RAISE EXCEPTION 'A failed: the unrelated couple game data was removed';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- B. deleting the user_id_b participant removes the other couple's game data
-- ---------------------------------------------------------------------------
DELETE FROM auth.users WHERE id = '00000000-0000-0000-0000-000000980204';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.users WHERE id = 980204) THEN
    RAISE EXCEPTION 'B failed: public.users 980204 outlived auth.users delete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = 980203) THEN
    RAISE EXCEPTION 'B failed: the partner user was deleted too';
  END IF;
  IF EXISTS (SELECT 1 FROM public.partnerships WHERE id = 980202) THEN
    RAISE EXCEPTION 'B failed: partnership 980202 outlived the user delete';
  END IF;
  IF EXISTS (SELECT 1 FROM public.game_questions WHERE id = 980202) THEN
    RAISE EXCEPTION 'B failed: game question 980202 outlived the user delete';
  END IF;
  IF EXISTS (SELECT 1 FROM public.game_answers WHERE game_id = 980202) THEN
    RAISE EXCEPTION 'B failed: answers for game 980202 outlived the user delete';
  END IF;
END $$;

ROLLBACK;

SELECT 'game-question-user-delete-cascade: passed (A user_id_a delete, B user_id_b delete, partnership/game/answers cascaded, unrelated couple intact)' AS result;
