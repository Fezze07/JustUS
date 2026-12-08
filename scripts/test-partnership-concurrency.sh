#!/usr/bin/env bash
# =============================================================================
# test-partnership-concurrency.sh — two-session serialization test for 34.3.
#
# Two invitations are pending for the same invited user. Two sessions accept a
# different invitation at the same time; acceptance must serialize on the
# member advisory lock, so exactly one transaction commits and the other fails
# with API-VALIDATION-012 (SQLSTATE 42501).
#
# The first session accepts, then holds its transaction open with pg_sleep
# while the second one tries to accept. The first session is detected through
# pg_stat_activity before the second starts, so the ordering is deterministic.
#
# Fixture users: 9301 (invitee), 9302 (sender A), 9303 (sender B). They are
# removed on exit. The script needs a `postgres`-role connection (psql).
#
# Usage:
#   scripts/test-partnership-concurrency.sh
#
# Connection resolution and skip behaviour match scripts/run-sql-tests.sh:
#   DATABASE_URL, or SUPABASE_DB_URL, or SUPABASE_URL + SUPABASE_DB_PASSWORD.
#   No database / no psql => SKIP (exit 0) unless SQL_REQUIRED=1.
# =============================================================================
set -uo pipefail

log()  { printf '%s\n' "$*"; }
err()  { printf '  x %s\n' "$*" >&2; }

resolve_db_url() {
  if [ -n "${DATABASE_URL:-}" ]; then
    printf '%s' "$DATABASE_URL"
    return 0
  fi

  if [ -n "${SUPABASE_DB_URL:-}" ]; then
    printf '%s' "$SUPABASE_DB_URL"
    return 0
  fi

  if [ -n "${SUPABASE_URL:-}" ] && [ -n "${SUPABASE_DB_PASSWORD:-}" ]; then
    local host rest
    host="${SUPABASE_URL#*://}"
    host="${host%%/*}"
    rest="postgres.${host}:5432/postgres?sslmode=require"
    printf 'postgresql://postgres:%s@%s' "$SUPABASE_DB_PASSWORD" "$rest"
    return 0
  fi

  return 1
}

if ! DB_URL="$(resolve_db_url)"; then
  if [ "${SQL_REQUIRED:-0}" = "1" ]; then
    err "No database configured and SQL_REQUIRED=1."
    err "Set one of: DATABASE_URL, SUPABASE_DB_URL, or (SUPABASE_URL + SUPABASE_DB_PASSWORD)."
    exit 1
  fi
  log "== Partnership concurrency test: SKIPPED (no database configured) =="
  exit 0
fi

if ! command -v psql >/dev/null 2>&1; then
  if [ "${SQL_REQUIRED:-0}" = "1" ]; then
    err "psql not found on PATH and SQL_REQUIRED=1."
    exit 1
  fi
  log "== Partnership concurrency test: SKIPPED (psql not installed) =="
  exit 0
fi

PSQL=(psql "$DB_URL" -X -v ON_ERROR_STOP=1 --quiet)
TMP_DIR="$(mktemp -d)"

cleanup() {
  "${PSQL[@]}" -c "DELETE FROM auth.users WHERE id IN ('00000000-0000-0000-0000-000000000931','00000000-0000-0000-0000-000000000932','00000000-0000-0000-0000-000000000933')" >/dev/null 2>&1 || true
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

cat > "$TMP_DIR/setup.sql" <<'SQL'
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000931', 'invitee@partnership-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000932', 'sender-a@partnership-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000933', 'sender-b@partnership-concurrency-test.local')
ON CONFLICT (id) DO NOTHING;

DELETE FROM public.partnerships
WHERE user_id_1 IN (9301, 9302, 9303) OR user_id_2 IN (9301, 9302, 9303);

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000931',
  '00000000-0000-0000-0000-000000000932',
  '00000000-0000-0000-0000-000000000933'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (9301, '00000000-0000-0000-0000-000000000931', 'invitee@partnership-concurrency-test.local'),
  (9302, '00000000-0000-0000-0000-000000000932', 'sender-a@partnership-concurrency-test.local'),
  (9303, '00000000-0000-0000-0000-000000000933', 'sender-b@partnership-concurrency-test.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9301, 'Invitee', 'CON931'),
  (9302, 'Sender A', 'CON932'),
  (9303, 'Sender B', 'CON933')
ON CONFLICT (user_id) DO UPDATE
  SET display_name = excluded.display_name,
      partnership_code = excluded.partnership_code;

INSERT INTO public.partnerships (user_id_1, user_id_2, status) VALUES
  (9302, 9301, 'pending'),
  (9303, 9301, 'pending');
SQL

cat > "$TMP_DIR/first.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000931"}';
SELECT public.partnership_accept((
  SELECT id FROM public.partnerships
  WHERE user_id_1 = 9302 AND user_id_2 = 9301 AND status = 'pending'
));
SELECT pg_sleep(15);
COMMIT;
SQL

cat > "$TMP_DIR/second.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000931"}';
SELECT public.partnership_accept((
  SELECT id FROM public.partnerships
  WHERE user_id_1 = 9303 AND user_id_2 = 9301 AND status = 'pending'
));
COMMIT;
SQL

if ! "${PSQL[@]}" -f "$TMP_DIR/setup.sql" >/dev/null; then
  err "failed to create the fixture users and invitations"
  exit 1
fi

PGAPPNAME=justus-partnership-concurrency "${PSQL[@]}" -f "$TMP_DIR/first.sql" \
  >"$TMP_DIR/first.log" 2>&1 &
FIRST_PID=$!

sleeping=0
for _ in $(seq 1 60); do
  sleep 0.5
  active="$("${PSQL[@]}" -tA -c "select count(*) from pg_stat_activity where state = 'active' and position('pg_' || 'sleep(15)' in query) > 0 and pid <> pg_backend_pid()")"
  if [ "${active:-0}" -gt 0 ]; then
    sleeping=1
    break
  fi
done

if [ "$sleeping" -ne 1 ]; then
  err "the first session never reached the post-accept hold"
  cat "$TMP_DIR/first.log" >&2
  wait "$FIRST_PID" 2>/dev/null
  exit 1
fi

"${PSQL[@]}" -f "$TMP_DIR/second.sql" >"$TMP_DIR/second.log" 2>&1
SECOND_STATUS=$?

wait "$FIRST_PID"
FIRST_STATUS=$?

FAILED=0

if [ "$FIRST_STATUS" -ne 0 ]; then
  err "the first acceptor failed (exit $FIRST_STATUS)"
  cat "$TMP_DIR/first.log" >&2
  FAILED=1
fi

if [ "$SECOND_STATUS" -eq 0 ]; then
  err "the second, concurrent accept also committed"
  cat "$TMP_DIR/second.log" >&2
  FAILED=1
fi

if ! grep -q 'API-VALIDATION-012' "$TMP_DIR/second.log"; then
  err "the second accept did not fail with API-VALIDATION-012"
  cat "$TMP_DIR/second.log" >&2
  FAILED=1
fi

state="$("${PSQL[@]}" -tA -c "select count(*) filter (where status = 'accepted') || '/' || count(*) filter (where status = 'pending') from public.partnerships where user_id_2 = 9301 and user_id_1 in (9302, 9303)")"
if [ "$state" != "1/1" ]; then
  err "expected exactly one accepted and one pending invitation, found '$state'"
  FAILED=1
fi

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi

log "== Partnership concurrency test: PASSED =="
