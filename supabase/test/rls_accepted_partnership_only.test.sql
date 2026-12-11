-- =============================================================================
-- Access to a partnership requires status = 'accepted'
-- (covers audit finding 2.2: partnership_is_member / partnership_is_partner)
-- =============================================================================
-- Run against the Supabase database (needs `psql`, Supabase MCP `execute_sql`,
-- or the SQL editor as `postgres`). Everything runs inside a transaction that
-- is ROLLED BACK, so it never leaves data behind.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/test/rls_accepted_partnership_only.test.sql
--
-- Any failed assertion raises an exception and aborts the script.
--
-- Assertion style used here:
--   * boolean helpers are compared with `IS DISTINCT FROM`, never `<>`, because
--     `NULL <> true` is NULL and a NULL return would pass silently;
--   * a write that RLS filters out reports 0 rows rather than raising, so the
--     row count is what is asserted; a WITH CHECK violation must be 42501 and
--     no other SQLSTATE is accepted;
--   * fixtures are verified as superuser before the role is switched, so a
--     broken fixture cannot make every later assertion pass by hiding rows.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- Fixtures (inserted as superuser, which bypasses RLS)
--   9001 alice <-> 9002 bob   : partnership 9001 accepted
--   9001 alice <-> 9003 carol : partnership 9002 pending  (alice is sender)
--   9001 alice <-> 9004 dave  : partnership 9003 cancelled
-- Shared rows are seeded per partnership so visibility can be asserted.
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

INSERT INTO public.drive_items (id, type, name, partnership_id) VALUES
  (9010, 'image', 'accepted-photo.png',  9001),
  (9011, 'image', 'pending-photo.png',   9002),
  (9012, 'image', 'cancelled-photo.png', 9003),
  (9013, 'image', 'accepted-deleted.png',  9001),
  (9014, 'image', 'pending-deleted.png',   9002),
  (9015, 'image', 'cancelled-deleted.png', 9003);

UPDATE public.drive_items SET deleted_at = now() WHERE id IN (9013, 9014, 9015);

INSERT INTO public.favorites (user_id, item_id) VALUES (9001, 9010);

INSERT INTO public.emojis (emoji_char) VALUES ('💖');

INSERT INTO public.drive_item_reactions (user_id, item_id, emoji_id)
  SELECT 9002, 9010, e.id FROM public.emojis e WHERE e.emoji_char = '💖';

INSERT INTO public.bucket_items (id, text, partnership_id) VALUES
  (9020, 'accepted-bucket',  9001),
  (9021, 'pending-bucket',   9002),
  (9022, 'cancelled-bucket', 9003);

INSERT INTO public.missyou (id, partnership_id) VALUES
  (9030, 9001),
  (9031, 9002),
  (9032, 9003);

INSERT INTO public.game_questions (id, partnership_id, question_code, user_id_a, user_id_b) VALUES
  (9040, 9001, 'game_q_accepted', 9001, 9002),
  (9041, 9002, 'game_q_pending',  9001, 9003),
  (9042, 9003, 'game_q_cancelled', 9001, 9004);

-- The wording lives in the bank now, so the codes above are seeded there too.
INSERT INTO public.game_question_bank (question_code, locale, text) VALUES
  ('game_q_accepted', 'it', 'accepted-q'),
  ('game_q_pending',  'it', 'pending-q'),
  ('game_q_cancelled', 'it', 'cancelled-q');

INSERT INTO public.game_answers (game_id, user_id, selected_option) VALUES
  (9040, 9001, 1),
  (9040, 9002, 2),
  (9041, 9001, 1),
  (9042, 9001, 1);

-- 9050/9053 are historical moods recorded before the accepted partnership
-- (partnership_id NULL); 9054/9055 were recorded inside partnership 9001.
INSERT INTO public.moods (id, user_id, mood_type_id, partnership_id) VALUES
  (9050, 9002, NULL, NULL),
  (9051, 9003, NULL, NULL),
  (9052, 9004, NULL, NULL),
  (9053, 9001, NULL, NULL),
  (9054, 9002, NULL, 9001),
  (9055, 9001, NULL, 9001);

-- ---------------------------------------------------------------------------
-- Pre-flight: as superuser, confirm the fixtures exist in the intended state.
-- Without this, a fixture that failed to insert would leave every visibility
-- count at 0 and the "must be 0" assertions would pass for the wrong reason.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF (SELECT status FROM public.partnerships WHERE id = 9001) IS DISTINCT FROM 'accepted' THEN
    RAISE EXCEPTION 'fixture failed: partnership 9001 is not accepted';
  END IF;
  IF (SELECT status FROM public.partnerships WHERE id = 9002) IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'fixture failed: partnership 9002 is not pending';
  END IF;
  IF (SELECT status FROM public.partnerships WHERE id = 9003) IS DISTINCT FROM 'cancelled' THEN
    RAISE EXCEPTION 'fixture failed: partnership 9003 is not cancelled';
  END IF;
  IF (SELECT count(*) FROM public.drive_items    WHERE id IN (9010, 9011, 9012)) <> 3
     OR (SELECT count(*) FROM public.bucket_items   WHERE id IN (9020, 9021, 9022)) <> 3
     OR (SELECT count(*) FROM public.missyou        WHERE id IN (9030, 9031, 9032)) <> 3
     OR (SELECT count(*) FROM public.game_questions WHERE id IN (9040, 9041, 9042)) <> 3 THEN
    RAISE EXCEPTION 'fixture failed: the shared-row fixtures are incomplete';
  END IF;
  IF (SELECT count(*) FROM public.drive_items
      WHERE id IN (9013, 9014, 9015) AND deleted_at IS NOT NULL) <> 3 THEN
    RAISE EXCEPTION 'fixture failed: the soft-deleted drive fixtures are incomplete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.favorites WHERE user_id = 9001 AND item_id = 9010) THEN
    RAISE EXCEPTION 'fixture failed: the favorite fixture is missing';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.drive_item_reactions r
    JOIN public.emojis e ON e.id = r.emoji_id
    WHERE r.user_id = 9002 AND r.item_id = 9010 AND e.emoji_char = '💖'
  ) THEN
    RAISE EXCEPTION 'fixture failed: the reaction fixture is missing';
  END IF;
  IF (SELECT count(*) FROM public.moods) <> 6 THEN
    RAISE EXCEPTION 'fixture failed: expected 6 mood rows';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Assertions evaluated as `authenticated` = alice
-- ---------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000001"}';

DO $$
BEGIN
  -- A. helpers: accepted -> true, pending/cancelled -> false
  IF public.partnership_is_member(9001) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'A failed: accepted partnership not recognized (got %)',
      coalesce(public.partnership_is_member(9001)::text, 'NULL');
  END IF;
  IF public.partnership_is_member(9002) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'A failed: pending partnership grants access (got %)',
      coalesce(public.partnership_is_member(9002)::text, 'NULL');
  END IF;
  IF public.partnership_is_member(9003) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'A failed: cancelled partnership grants access (got %)',
      coalesce(public.partnership_is_member(9003)::text, 'NULL');
  END IF;
  IF public.partnership_is_partner(9002) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'A failed: accepted partner not recognized (got %)',
      coalesce(public.partnership_is_partner(9002)::text, 'NULL');
  END IF;
  IF public.partnership_is_partner(9003) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'A failed: pending counterpart treated as partner (got %)',
      coalesce(public.partnership_is_partner(9003)::text, 'NULL');
  END IF;
  IF public.partnership_is_partner(9004) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'A failed: cancelled counterpart treated as partner (got %)',
      coalesce(public.partnership_is_partner(9004)::text, 'NULL');
  END IF;

  -- B. shared tables: only the accepted partnership's rows are visible
  IF (SELECT count(*) FROM public.drive_items WHERE id IN (9010, 9011, 9012)) <> 1 THEN
    RAISE EXCEPTION 'B failed: drive_items visibility != 1 (pending/cancelled leak)';
  END IF;
  IF (SELECT count(*) FROM public.drive_items WHERE id = 9010) <> 1 THEN
    RAISE EXCEPTION 'B failed: accepted drive row not readable';
  END IF;

  IF (SELECT count(*) FROM public.bucket_items WHERE id IN (9020, 9021, 9022)) <> 1 THEN
    RAISE EXCEPTION 'B failed: bucket_items visibility != 1 (pending/cancelled leak)';
  END IF;
  IF (SELECT count(*) FROM public.missyou     WHERE id IN (9030, 9031, 9032)) <> 1 THEN
    RAISE EXCEPTION 'B failed: missyou visibility != 1 (pending/cancelled leak)';
  END IF;
  IF (SELECT count(*) FROM public.game_questions WHERE id IN (9040, 9041, 9042)) <> 1 THEN
    RAISE EXCEPTION 'B failed: game_questions visibility != 1 (pending/cancelled leak)';
  END IF;

  -- C. transitive policy: game_answers are only visible through an accepted game
  IF (SELECT count(*) FROM public.game_answers WHERE game_id IN (9040, 9041, 9042)) <> 2 THEN
    RAISE EXCEPTION 'C failed: game_answers visibility != 2 (pending/cancelled leak)';
  END IF;
  IF (SELECT count(*) FROM public.game_answers WHERE game_id = 9040) <> 2 THEN
    RAISE EXCEPTION 'C failed: the accepted game''s two answers are not both readable';
  END IF;

  -- D. moods: own rows always, partner rows only inside the accepted partnership
  IF (SELECT count(*) FROM public.moods) <> 3 THEN
    RAISE EXCEPTION 'D failed: expected own historical + accepted couple moods only';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE id = 9053) <> 1 THEN
    RAISE EXCEPTION 'D failed: alice lost her own historical mood';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE id = 9050) <> 0 THEN
    RAISE EXCEPTION 'D failed: bob''s pre-partnership mood is visible to alice';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE user_id = 9002) <> 1 THEN
    RAISE EXCEPTION 'D failed: the accepted partner mood is not readable';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE partnership_id = 9001) <> 2 THEN
    RAISE EXCEPTION 'D failed: the accepted couple''s moods are not both readable';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE user_id IN (9003, 9004)) <> 0 THEN
    RAISE EXCEPTION 'D failed: pending/cancelled counterpart mood readable';
  END IF;

  -- E. v_drive_dashboard (legacy, removed in 41.3) still returns the accepted
  --    partnership's rows and does not distinguish tombstones.
  IF (SELECT count(*) FROM public.v_drive_dashboard) <> 2 THEN
    RAISE EXCEPTION 'E failed: v_drive_dashboard does not return the accepted partnership rows';
  END IF;
  IF (SELECT count(*) FROM public.v_drive_dashboard WHERE id = 9010) <> 1 THEN
    RAISE EXCEPTION 'E failed: v_drive_dashboard hides accepted row';
  END IF;

  -- E2. v_drive_active_items returns only active accepted-partnership rows and
  --     preserves the gallery output: columns, is_favorite and reactions.
  IF (SELECT count(*) FROM public.v_drive_active_items) <> 1 THEN
    RAISE EXCEPTION 'E2 failed: v_drive_active_items leaks pending/cancelled/deleted rows';
  END IF;
  IF (SELECT count(*) FROM public.v_drive_active_items WHERE id = 9010) <> 1 THEN
    RAISE EXCEPTION 'E2 failed: v_drive_active_items hides the accepted active row';
  END IF;
  IF (SELECT count(*) FROM public.v_drive_active_items WHERE id IN (9011, 9012, 9013)) <> 0 THEN
    RAISE EXCEPTION 'E2 failed: v_drive_active_items returns a non-active row';
  END IF;
  IF (SELECT is_favorite FROM public.v_drive_active_items WHERE id = 9010) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'E2 failed: v_drive_active_items lost is_favorite';
  END IF;
  IF (SELECT reactions -> 0 ->> 'user_id' FROM public.v_drive_active_items WHERE id = 9010) IS DISTINCT FROM '9002'
     OR (SELECT reactions -> 0 ->> 'emoji_char' FROM public.v_drive_active_items WHERE id = 9010) IS DISTINCT FROM '💖' THEN
    RAISE EXCEPTION 'E2 failed: v_drive_active_items lost reaction aggregation';
  END IF;
  IF (SELECT array_agg(column_name::text ORDER BY ordinal_position)
        FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'v_drive_active_items')
     IS DISTINCT FROM ARRAY['id', 'partnership_id', 'name', 'original_name', 'type',
                            'size', 'created_at', 'updated_at', 'is_favorite',
                            'reactions', 'metadata'] THEN
    RAISE EXCEPTION 'E2 failed: v_drive_active_items changed its column set';
  END IF;

  -- E3. v_drive_deleted_items returns only tombstones and only the columns
  --     needed for tombstone reconciliation and media-cache invalidation.
  IF (SELECT count(*) FROM public.v_drive_deleted_items) <> 1 THEN
    RAISE EXCEPTION 'E3 failed: v_drive_deleted_items leaks pending/cancelled/active rows';
  END IF;
  IF (SELECT count(*) FROM public.v_drive_deleted_items WHERE id = 9013) <> 1 THEN
    RAISE EXCEPTION 'E3 failed: v_drive_deleted_items hides the accepted tombstone';
  END IF;
  IF (SELECT count(*) FROM public.v_drive_deleted_items WHERE id IN (9010, 9014, 9015)) <> 0 THEN
    RAISE EXCEPTION 'E3 failed: v_drive_deleted_items returns a non-tombstone row';
  END IF;
  IF (SELECT deleted_at FROM public.v_drive_deleted_items WHERE id = 9013) IS NULL THEN
    RAISE EXCEPTION 'E3 failed: v_drive_deleted_items lost deleted_at';
  END IF;
  IF (SELECT array_agg(column_name::text ORDER BY ordinal_position)
        FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'v_drive_deleted_items')
     IS DISTINCT FROM ARRAY['id', 'partnership_id', 'name', 'metadata',
                            'updated_at', 'deleted_at'] THEN
    RAISE EXCEPTION 'E3 failed: v_drive_deleted_items exposes the wrong columns';
  END IF;

  -- E4. both views are security_invoker, so the drive_items RLS policy applies.
  IF NOT EXISTS (
    SELECT 1 FROM pg_class
    WHERE oid = 'public.v_drive_active_items'::regclass
      AND 'security_invoker=true' = ANY (coalesce(reloptions, ARRAY[]::text[]))
  ) THEN
    RAISE EXCEPTION 'E4 failed: v_drive_active_items is not security_invoker';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_class
    WHERE oid = 'public.v_drive_deleted_items'::regclass
      AND 'security_invoker=true' = ANY (coalesce(reloptions, ARRAY[]::text[]))
  ) THEN
    RAISE EXCEPTION 'E4 failed: v_drive_deleted_items is not security_invoker';
  END IF;
END $$;

-- F. the accepted partnership stays writable for the tables that still allow
--    client writes (no regression). drive_items is read-only for clients since
--    39.2 and is covered by drive_items_client_read_only.test.sql.
DO $$
DECLARE
  v_rows int;
BEGIN
  UPDATE public.bucket_items SET text = 'accepted-edit' WHERE id = 9020;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'F failed: update of the accepted bucket row matched % row(s)', v_rows;
  END IF;
END $$;

-- G. inserting into a pending/cancelled partnership must be rejected by WITH
--    CHECK with 42501. A foreign key or check-constraint failure would mean
--    RLS was not what stopped it, so the SQLSTATE is pinned exactly.
DO $$
DECLARE
  v_state text;
BEGIN
  BEGIN
    INSERT INTO public.bucket_items (id, text, partnership_id)
    VALUES (9092, 'cancelled-insert', 9003);
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;

  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'G failed: insert into cancelled partnership gave %, expected 42501',
      coalesce(v_state, 'no error (the insert was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Recipient side of the pending invitation (bob is accepted, carol/dave not)
-- ---------------------------------------------------------------------------
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000002"}';
DO $$
BEGIN
  IF public.partnership_is_member(9001) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'H1 failed: bob lost accepted access';
  END IF;
  IF public.partnership_is_partner(9001) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'H1 failed: bob does not see alice as partner';
  END IF;
  IF (SELECT count(*) FROM public.moods) <> 3 THEN
    RAISE EXCEPTION 'H1 failed: bob cannot see the accepted couple moods';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE id = 9050) <> 1 THEN
    RAISE EXCEPTION 'H1 failed: bob lost his own historical mood';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE id = 9053) <> 0 THEN
    RAISE EXCEPTION 'H1 failed: alice''s pre-partnership mood is visible to bob';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE user_id = 9001) <> 1 THEN
    RAISE EXCEPTION 'H1 failed: bob can read more than alice''s accepted mood';
  END IF;
END $$;

-- carol: pending request sender is not a partner (her own mood remains readable)
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000003"}';
DO $$
BEGIN
  IF public.partnership_is_member(9002) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'H2 failed: carol granted access to her pending partnership';
  END IF;
  IF public.partnership_is_partner(9001) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'H2 failed: carol sees alice as partner on a pending request';
  END IF;
  IF (SELECT count(*) FROM public.drive_items) <> 0 THEN
    RAISE EXCEPTION 'H2 failed: carol can read pending-partnership drive rows';
  END IF;
  IF (SELECT count(*) FROM public.bucket_items) <> 0 THEN
    RAISE EXCEPTION 'H2 failed: carol can read pending-partnership bucket rows';
  END IF;
  IF (SELECT count(*) FROM public.moods) <> 1 THEN
    RAISE EXCEPTION 'H2 failed: carol can read partner moods on a pending request';
  END IF;
END $$;

-- dave: cancelled request grants nothing (his own mood remains readable)
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000004"}';
DO $$
BEGIN
  IF public.partnership_is_member(9003) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'H3 failed: dave granted access to his cancelled partnership';
  END IF;
  IF public.partnership_is_partner(9001) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'H3 failed: dave sees alice as partner on a cancelled request';
  END IF;
  IF (SELECT count(*) FROM public.moods) <> 1 THEN
    RAISE EXCEPTION 'H3 failed: dave can read another user mood (own only expected)';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE user_id IN (9001, 9002, 9003)) <> 0 THEN
    RAISE EXCEPTION 'H3 failed: dave can read alice/bob side moods on a cancelled request';
  END IF;
END $$;

-- Unauthenticated (anon) must see nothing. drive_items has no client privilege
-- since 39.2, and game_questions/missyou/moods have none since 39.3, so direct
-- reads and the security_invoker Drive views raise 42501 instead of returning 0
-- rows. Tables whose policies now target authenticated only
-- (bucket_items, game_answers, drive_item_reactions) return 0 rows.
RESET ROLE;
RESET request.jwt.claims;
SET LOCAL ROLE anon;
DO $$
DECLARE
  v_state text;
BEGIN
  BEGIN
    PERFORM count(*) FROM public.drive_items;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: drive_items read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  IF (SELECT count(*) FROM public.bucket_items)    <> 0 THEN
    RAISE EXCEPTION 'anon failed: bucket_items visible';
  END IF;

  -- game_answers now targets authenticated (39.4), so anon has no applicable
  -- policy and reads zero rows instead of evaluating the parent subquery.
  IF (SELECT count(*) FROM public.game_answers)    <> 0 THEN
    RAISE EXCEPTION 'anon failed: game_answers visible';
  END IF;
  IF (SELECT count(*) FROM public.drive_item_reactions) <> 0 THEN
    RAISE EXCEPTION 'anon failed: drive_item_reactions visible';
  END IF;

  -- missyou, game_questions and moods are read-only for authenticated and have
  -- no anon SELECT privilege since 39.3, so the read is rejected by the grant
  -- system rather than filtered to zero rows.
  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.missyou;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: missyou read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.game_questions;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: game_questions read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.moods;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: moods read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.v_drive_dashboard;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: v_drive_dashboard read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.v_drive_active_items;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: v_drive_active_items read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;

  v_state := NULL;
  BEGIN
    PERFORM count(*) FROM public.v_drive_deleted_items;
  EXCEPTION WHEN OTHERS THEN
    v_state := SQLSTATE;
  END;
  IF v_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'anon failed: v_drive_deleted_items read gave %, expected 42501',
      coalesce(v_state, 'no error (the read was allowed)');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- I. service_role retains full access (RLS bypass preserved)
-- ---------------------------------------------------------------------------
RESET ROLE;
SET LOCAL ROLE service_role;
DO $$
DECLARE
  v_rows int;
BEGIN
  IF (SELECT count(*) FROM public.drive_items WHERE id IN (9010, 9011, 9012)) <> 3 THEN
    RAISE EXCEPTION 'I failed: service_role lost drive_items access';
  END IF;
  IF (SELECT count(*) FROM public.bucket_items WHERE id IN (9020, 9021, 9022)) <> 3 THEN
    RAISE EXCEPTION 'I failed: service_role lost bucket_items access';
  END IF;
  IF (SELECT count(*) FROM public.missyou WHERE id IN (9030, 9031, 9032)) <> 3 THEN
    RAISE EXCEPTION 'I failed: service_role lost missyou access';
  END IF;
  IF (SELECT count(*) FROM public.game_questions WHERE id IN (9040, 9041, 9042)) <> 3 THEN
    RAISE EXCEPTION 'I failed: service_role lost game_questions access';
  END IF;
  IF (SELECT count(*) FROM public.moods WHERE id IN (9050, 9051, 9052, 9053, 9054, 9055)) <> 6 THEN
    RAISE EXCEPTION 'I failed: service_role lost moods access';
  END IF;

  -- Write through the bypass, so "it can read" is not mistaken for "it can act".
  UPDATE public.bucket_items SET text = 'service-edit' WHERE id = 9021;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'I failed: service_role update matched % row(s)', v_rows;
  END IF;
END $$;

ROLLBACK;

SELECT 'accepted-partnership-only: passed (pre-flight, A helpers, B shared tables, C transitive game_answers, D moods, E v_drive_dashboard, E2/E3/E4 active and deleted Drive views, F accepted bucket writes, G cancelled insert, H1/H2/H3 counterpart sides, anon, I service_role)' AS result;