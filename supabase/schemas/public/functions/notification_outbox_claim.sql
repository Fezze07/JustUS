CREATE OR REPLACE FUNCTION public.notification_outbox_claim (
  p_worker_id text,
  p_limit integer DEFAULT 10,
  p_lease_seconds integer DEFAULT 60
)
  RETURNS SETOF public.notification_outbox
  LANGUAGE plpgsql
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_now timestamp with time zone := now();
  v_limit integer := GREATEST(1, LEAST(coalesce(p_limit, 10), 100));
  v_lease_secs integer := GREATEST(5, coalesce(p_lease_seconds, 60));
BEGIN
  IF p_worker_id IS NULL OR btrim(p_worker_id) = '' THEN
    RAISE EXCEPTION 'notification_outbox_claim: p_worker_id is required';
  END IF;

  UPDATE public.notification_outbox
  SET
    status = CASE
      WHEN attempts >= max_attempts THEN 'exhausted'::text
      ELSE 'pending'::text
    END,
    next_attempt_at = CASE
      WHEN attempts >= max_attempts THEN next_attempt_at
      ELSE v_now
    END,
    exhausted_at = CASE
      WHEN attempts >= max_attempts THEN coalesce(exhausted_at, v_now)
      ELSE exhausted_at
    END,
    last_error = CASE
      WHEN attempts >= max_attempts THEN coalesce(last_error, 'Worker lease expired after max attempts')
      ELSE coalesce(last_error, 'Worker lease expired; recovered for retry')
    END,
    locked_at = NULL,
    locked_until = NULL,
    locked_by = NULL
  WHERE status = 'processing'::text
    AND locked_until IS NOT NULL
    AND locked_until <= v_now;

  RETURN QUERY
  WITH candidate AS (
    SELECT o.id
    FROM public.notification_outbox o
    WHERE o.status = 'pending'::text
      AND o.next_attempt_at <= v_now
    ORDER BY o.next_attempt_at ASC, o.id ASC
    LIMIT v_limit
    FOR UPDATE SKIP LOCKED
  )
  UPDATE public.notification_outbox o
  SET
    status = 'processing'::text,
    attempts = o.attempts + 1,
    locked_at = v_now,
    locked_until = v_now + make_interval(secs => v_lease_secs),
    locked_by = p_worker_id
  FROM candidate c
  WHERE o.id = c.id
  RETURNING o.*;
END;
$function$;

REVOKE ALL ON FUNCTION "public"."notification_outbox_claim"(text, integer, integer) FROM PUBLIC, "anon", "authenticated";
GRANT EXECUTE ON FUNCTION "public"."notification_outbox_claim"(text, integer, integer) TO "postgres", "service_role";
