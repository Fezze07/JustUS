#!/usr/bin/env bash
# =============================================================================
# test-notification-outbox-concurrency.sh — two-session test for the atomic
# answerReminder cooldown in notification_outbox_enqueue().
#
# The first session enqueues a reminder for sender 9601 and then holds its
# transaction open with pg_sleep. The second session enqueues another reminder
# for the same sender through a different recipient. The sender-scoped advisory
# lock serializes them, so after the first transaction commits the second one
# must observe the cooldown and return a cooldown result instead of inserting a
# second job.
#
# Fixture users: 9601-9603, removed on exit. The script needs a `postgres`-role
# connection (psql).
#
# Usage:
#   scripts/db/concurrency/test-notification-outbox-concurrency.sh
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
  log "== Notification outbox concurrency test: SKIPPED (no database configured) =="
  exit 0
fi

if ! command -v psql >/dev/null 2>&1; then
  if [ "${SQL_REQUIRED:-0}" = "1" ]; then
    err "psql not found on PATH and SQL_REQUIRED=1."
    exit 1
  fi
  log "== Notification outbox concurrency test: SKIPPED (psql not installed) =="
  exit 0
fi

PSQL=(psql "$DB_URL" -X -v ON_ERROR_STOP=1 --quiet)
TMP_DIR="$(mktemp -d)"

cat > "$TMP_DIR/cleanup.sql" <<'SQL'
DELETE FROM auth.users WHERE id IN (
  '00000000-0000-0000-0000-000000000961',
  '00000000-0000-0000-0000-000000000962',
  '00000000-0000-0000-0000-000000000963'
);
SQL

cleanup() {
  "${PSQL[@]}" -f "$TMP_DIR/cleanup.sql" >/dev/null 2>&1 || true
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

cat > "$TMP_DIR/setup.sql" <<'SQL'
INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-0000-0000-000000000961', 'sender@outbox-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000962', 'recipient-a@outbox-concurrency-test.local'),
  ('00000000-0000-0000-0000-000000000963', 'recipient-b@outbox-concurrency-test.local')
ON CONFLICT (id) DO NOTHING;

DELETE FROM public.notification_outbox
WHERE sender_id IN (9601, 9602, 9603)
   OR receiver_id IN (9601, 9602, 9603);

DELETE FROM public.users
WHERE auth_id IN (
  '00000000-0000-0000-0000-000000000961',
  '00000000-0000-0000-0000-000000000962',
  '00000000-0000-0000-0000-000000000963'
);

INSERT INTO public.users (id, auth_id, email) VALUES
  (9601, '00000000-0000-0000-0000-000000000961', 'sender@outbox-concurrency-test.local'),
  (9602, '00000000-0000-0000-0000-000000000962', 'recipient-a@outbox-concurrency-test.local'),
  (9603, '00000000-0000-0000-0000-000000000963', 'recipient-b@outbox-concurrency-test.local');
SQL

cat > "$TMP_DIR/first.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE service_role;
DO $$
DECLARE
  v_res jsonb;
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9602,
    p_sender_id => 9601,
    p_notification_key => 'answerReminder'
  ) INTO v_res;

  IF jsonb_typeof(v_res -> 'job') IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'first reminder was not accepted: %', v_res;
  END IF;

  PERFORM pg_sleep(15);
END $$;
COMMIT;
SQL

cat > "$TMP_DIR/second.sql" <<'SQL'
BEGIN;
SET LOCAL ROLE service_role;
DO $$
DECLARE
  v_res jsonb;
BEGIN
  SELECT public.notification_outbox_enqueue(
    p_receiver_id => 9603,
    p_sender_id => 9601,
    p_notification_key => 'answerReminder'
  ) INTO v_res;

  IF (v_res ->> 'cooldown')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'the concurrent reminder was not rejected by the cooldown: %', v_res;
  END IF;

  IF jsonb_typeof(v_res -> 'job') IS DISTINCT FROM 'null' THEN
    RAISE EXCEPTION 'the cooldown result returned a job: %', v_res;
  END IF;
END $$;
COMMIT;
SQL

if ! "${PSQL[@]}" -f "$TMP_DIR/setup.sql" >/dev/null; then
  err "failed to create the fixture users"
  exit 1
fi

PGAPPNAME=justus-notification-outbox-concurrency "${PSQL[@]}" -f "$TMP_DIR/first.sql" \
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
  err "the first session never reached the post-call hold"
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
  err "the first reminder failed (exit $FIRST_STATUS)"
  cat "$TMP_DIR/first.log" >&2
  FAILED=1
fi

if [ "$SECOND_STATUS" -ne 0 ]; then
  err "the concurrent reminder was not rejected by the cooldown (exit $SECOND_STATUS)"
  cat "$TMP_DIR/second.log" >&2
  FAILED=1
fi

rows="$("${PSQL[@]}" -tA -c "select count(*) from public.notification_outbox where sender_id = 9601 and notification_key = 'answerReminder'")"
if [ "$rows" != "1" ]; then
  err "expected exactly one reminder row for the sender, found '$rows'"
  FAILED=1
fi

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi

log "== Notification outbox concurrency test: PASSED =="
