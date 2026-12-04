CREATE OR REPLACE FUNCTION public.notification_outbox_enqueue (
  p_receiver_id integer,
  p_sender_id integer DEFAULT NULL,
  p_type text DEFAULT 'partner',
  p_notification_key text DEFAULT NULL,
  p_payload jsonb DEFAULT '{}'::jsonb,
  p_idempotency_key text DEFAULT NULL,
  p_max_attempts integer DEFAULT 5,
  p_next_attempt_at timestamp with time zone DEFAULT NULL
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_job public.notification_outbox%ROWTYPE;
  v_inserted boolean := false;
BEGIN
  INSERT INTO public.notification_outbox (
    receiver_id,
    sender_id,
    type,
    notification_key,
    payload,
    idempotency_key,
    status,
    attempts,
    max_attempts,
    next_attempt_at
  )
  VALUES (
    p_receiver_id,
    p_sender_id,
    coalesce(p_type, 'partner'),
    p_notification_key,
    coalesce(p_payload, '{}'::jsonb),
    p_idempotency_key,
    'pending',
    0,
    coalesce(p_max_attempts, 5),
    coalesce(p_next_attempt_at, now())
  )
  ON CONFLICT (idempotency_key) DO NOTHING
  RETURNING * INTO v_job;

  IF v_job.id IS NOT NULL THEN
    v_inserted := true;
  ELSIF p_idempotency_key IS NOT NULL THEN
    SELECT *
    INTO v_job
    FROM public.notification_outbox
    WHERE idempotency_key = p_idempotency_key;
  END IF;

  IF v_job.id IS NULL THEN
    RAISE EXCEPTION 'notification_outbox_enqueue: failed to persist or resolve job';
  END IF;

  RETURN jsonb_build_object(
    'job', to_jsonb(v_job),
    'deduplicated', NOT v_inserted
  );
END;
$function$;

REVOKE ALL ON FUNCTION "public"."notification_outbox_enqueue"(integer, integer, text, text, jsonb, text, integer, timestamp with time zone) FROM PUBLIC, "anon", "authenticated";
GRANT EXECUTE ON FUNCTION "public"."notification_outbox_enqueue"(integer, integer, text, text, jsonb, text, integer, timestamp with time zone) TO "postgres", "service_role";
