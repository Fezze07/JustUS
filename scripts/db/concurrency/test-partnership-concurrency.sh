#!/usr/bin/env bash
# =============================================================================
# test-partnership-concurrency.sh — two-session serialization tests for 34.3
# (acceptance) and 34.4 (outgoing request creation).
#
# A. Acceptance: two invitations are pending for the same invited user. Two
#    sessions accept a different invitation at the same time; acceptance must
#    serialize on the member advisory lock, so exactly one transaction commits
#    and the other fails with API-VALIDATION-012 (SQLSTATE 42501).
#
# B. Request creation: one sender asks two different recipients at the same
#    time. Creation must serialize on the sender advisory lock, so exactly one
#    pending outgoing request commits and the other fails with
#    API-VALIDATION-004. A different sender can still invite the same recipient
#    (multiple incoming pending invitations stay legitimate).
#
# In each scenario the first session performs its RPC, then holds its
# transaction open with pg_sleep while the second one tries. The first session
# is detected through pg_stat_activity before the second starts, so the ordering
# is deterministic.
#
# Fixture users: 9301-9303 (acceptance), 9401-9404 (request creation). They are
# removed on exit. The script needs a `postgres`-role connection (psql).
#
# Usage:
#   scripts/db/concurrency/test-partnership-concurrency.sh
#
# Connection resolution and skip behaviour match scripts/db/run-sql-tests.sh:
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

cat > "$TMP_DIR/cleanup.sql" <<'SQL'
DELETE FROM auth.users WHERE id IN (
  '00000000-0000-0000-0000-000000000931',
  '00000000-0000-0000-0000-000000000932',
  '00000000-0000-0000-0000-000000000933',
  '00000000-0000-0000-0000-000000000941',
  '00000000-0000-0000-0000-000000000942',
  '00000000-0000-0000-0000-000000000943',
  '00000000-0000-0000-0000-000000000944'
);
SQL

cleanup() {
  "${PSQL[@]}" -f "$TMP_DIR/cleanup.sql" >/dev/null 2>&1 || true
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

cat > "$TMP_DIR/setup.sql" <<'SQL'
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000931', 'invitee@partnership-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000932', 'sender-a@partnership-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000933', 'sender-b@partnership-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000941', 'sender@partnership-request-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000942', 'recipient-a@partnership-request-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000943', 'recipient-b@partnership-request-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000944', 'other-sender@partnership-request-concurrency-test.local')
ON CONFLICT (id) DO NOTHING;

DELETE FROM public.partnerships
WHERE user_id_1 IN (9301, 9302, 9303, 9401, 9402, 9403, 9404)
   OR user_id_2 IN (9301, 9302, 9303, 9401, 9402, 9403, 9404);

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000931',
  '00000000-0000-0000-0000-000000000932',
  '00000000-0000-0000-0000-000000000933',
  '00000000-0000-0000-0000-000000000941',
  '00000000-0000-0000-0000-000000000942',
  '00000000-0000-0000-0000-000000000943',
  '00000000-0000-0000-0000-000000000944'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (9301, '00000000-0000-0000-0000-000000000931', 'invitee@partnership-concurrency-test.local'),
  (9302, '00000000-0000-0000-0000-000000000932', 'sender-a@partnership-concurrency-test.local'),
  (9303, '00000000-0000-0000-0000-000000000933', 'sender-b@partnership-concurrency-test.local'),
  (9401, '00000000-0000-0000-0000-000000000941', 'sender@partnership-request-concurrency-test.local'),
  (9402, '00000000-0000-0000-0000-000000000942', 'recipient-a@partnership-request-concurrency-test.local'),
  (9403, '00000000-0000-0000-0000-000000000943', 'recipient-b@partnership-request-concurrency-test.local'),
  (9404, '00000000-0000-0000-0000-000000000944', 'other-sender@partnership-request-concurrency-test.local');

INSERT INTO public.user_profiles (user_id, display_name, partnership_code) VALUES
  (9301, 'Invitee', 'CON931'),
  (9302, 'Sender A', 'CON932'),
  (9303, 'Sender B', 'CON933'),
  (9401, 'Sender', 'REQ941'),
  (9402, 'Recipient A', 'REQ942'),
  (9403, 'Recipient B', 'REQ943'),
  (9404, 'Other Sender', 'REQ944')
ON CONFLICT (user_id) DO UPDATE
  SET display_name = excluded.display_name,
      partnership_code = excluded.partnership_code;

INSERT INTO public.partnerships (user_id_1, user_id_2, status) VALUES
  (9302, 9301, 'pending'),
  (9303, 9301, 'pending');
SQL

cat > "$TMP_DIR/accept-first.sql" <<'SQL'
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

cat > "$TMP_DIR/accept-second.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims TO '{"sub":"00000000-0000-0000-0000-000000000931"}';
SELECT public.partnership_accept((
  SELECT id FROM public.partnerships
  WHERE user_id_1 = 9303 AND user_id_2 = 9301 AND status = 'pending'
));
COMMIT;
SQL

cat > "$TMP_DIR/request-first.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE service_role;
SELECT public.partnership_request(
  'recipient-a@partnership-request-concurrency-test.local', 'REQ942', 9401
);
SELECT pg_sleep(15);
COMMIT;
SQL

cat > "$TMP_DIR/request-second.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE service_role;
SELECT public.partnership_request(
  'recipient-b@partnership-request-concurrency-test.local', 'REQ943', 9401
);
COMMIT;
SQL

cat > "$TMP_DIR/request-other-sender.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE service_role;
SELECT public.partnership_request(
  'recipient-a@partnership-request-concurrency-test.local', 'REQ942', 9404
);
COMMIT;
SQL

if ! "${PSQL[@]}" -f "$TMP_DIR/setup.sql" >/dev/null; then
  err "failed to create the fixture users and invitations"
  exit 1
fi

PAIR_FIRST_STATUS=0
PAIR_SECOND_STATUS=0

# Runs <first> in the background, waits until its pg_sleep is visible, then runs
# <second> while <first> still holds its transaction open.
run_pair() {
  local tag="$1"
  local first="$2"
  local second="$3"
  local sleeping=0
  local active
  local pid

  PGAPPNAME=justus-partnership-concurrency "${PSQL[@]}" -f "$TMP_DIR/$first" \
    >"$TMP_DIR/$tag-first.log" 2>&1 &
  pid=$!

  for _ in $(seq 1 60); do
    sleep 0.5
    active="$("${PSQL[@]}" -tA -c "select count(*) from pg_stat_activity where state = 'active' and position('pg_' || 'sleep(15)' in query) > 0 and pid <> pg_backend_pid()")"
    if [ "${active:-0}" -gt 0 ]; then
      sleeping=1
      break
    fi
  done

  if [ "$sleeping" -ne 1 ]; then
    err "[$tag] the first session never reached the post-call hold"
    cat "$TMP_DIR/$tag-first.log" >&2
    wait "$pid" 2>/dev/null
    PAIR_FIRST_STATUS=1
    PAIR_SECOND_STATUS=1
    return 1
  fi

  "${PSQL[@]}" -f "$TMP_DIR/$second" >"$TMP_DIR/$tag-second.log" 2>&1
  PAIR_SECOND_STATUS=$?

  wait "$pid"
  PAIR_FIRST_STATUS=$?
  return 0
}

scalar() {
  "${PSQL[@]}" -tA -c "$1"
}

FAILED=0

# ---------------------------------------------------------------------------
# A. two simultaneous acceptances for one invitee
# ---------------------------------------------------------------------------
if ! run_pair acceptance accept-first.sql accept-second.sql; then
  FAILED=1
fi

if [ "${PAIR_FIRST_STATUS:-0}" -ne 0 ]; then
  err "acceptance: the first acceptor failed (exit $PAIR_FIRST_STATUS)"
  cat "$TMP_DIR/acceptance-first.log" >&2
  FAILED=1
fi

if [ "${PAIR_SECOND_STATUS:-0}" -eq 0 ]; then
  err "acceptance: the second, concurrent accept also committed"
  cat "$TMP_DIR/acceptance-second.log" >&2
  FAILED=1
fi

if ! grep -q 'API-VALIDATION-012' "$TMP_DIR/acceptance-second.log"; then
  err "acceptance: the second accept did not fail with API-VALIDATION-012"
  cat "$TMP_DIR/acceptance-second.log" >&2
  FAILED=1
fi

acceptance_state="$(scalar "select count(*) filter (where status = 'accepted') || '/' || count(*) filter (where status = 'pending') from public.partnerships where user_id_2 = 9301 and user_id_1 in (9302, 9303)")"
if [ "$acceptance_state" != "1/1" ]; then
  err "acceptance: expected exactly one accepted and one pending invitation, found '$acceptance_state'"
  FAILED=1
fi

# ---------------------------------------------------------------------------
# B. one sender asks two recipients at the same time
# ---------------------------------------------------------------------------
if ! run_pair request request-first.sql request-second.sql; then
  FAILED=1
fi

if [ "${PAIR_FIRST_STATUS:-0}" -ne 0 ]; then
  err "request: the first request failed (exit $PAIR_FIRST_STATUS)"
  cat "$TMP_DIR/request-first.log" >&2
  FAILED=1
fi

if [ "${PAIR_SECOND_STATUS:-0}" -eq 0 ]; then
  err "request: the second, concurrent request also committed"
  cat "$TMP_DIR/request-second.log" >&2
  FAILED=1
fi

if ! grep -q 'API-VALIDATION-004' "$TMP_DIR/request-second.log"; then
  err "request: the second request did not fail with API-VALIDATION-004"
  cat "$TMP_DIR/request-second.log" >&2
  FAILED=1
fi

sender_rows="$(scalar "select count(*) from public.partnerships where user_id_1 = 9401")"
if [ "$sender_rows" != "1" ]; then
  err "request: expected one outgoing request for the sender, found '$sender_rows'"
  FAILED=1
fi

"${PSQL[@]}" -f "$TMP_DIR/request-other-sender.sql" >"$TMP_DIR/request-other.log" 2>&1
OTHER_STATUS=$?
if [ "$OTHER_STATUS" -ne 0 ]; then
  err "request: a different sender could not invite the same recipient"
  cat "$TMP_DIR/request-other.log" >&2
  FAILED=1
fi

incoming_rows="$(scalar "select count(*) from public.partnerships where user_id_2 = 9402 and status = 'pending'")"
if [ "$incoming_rows" != "2" ]; then
  err "request: expected two pending incoming invitations for the recipient, found '$incoming_rows'"
  FAILED=1
fi

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi

log "== Partnership concurrency test: PASSED =="
