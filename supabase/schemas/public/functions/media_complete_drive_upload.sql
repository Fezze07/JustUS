CREATE OR REPLACE FUNCTION public.media_complete_drive_upload (
  p_actor_id integer,
  p_partnership_id integer,
  p_type text,
  p_name text,
  p_original_name text,
  p_mime_type text,
  p_size bigint,
  p_metadata jsonb DEFAULT '{}'::jsonb
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_partnership public.partnerships%ROWTYPE;
  v_prefix text;
  v_partner_id integer;
  v_sender_name text;
  v_item public.drive_items%ROWTYPE;
  v_params jsonb;
  v_payload jsonb;
  v_metadata jsonb;
  v_upload_id text;
  v_enqueue jsonb;
  v_job_id bigint;
  v_notification_enqueued boolean := false;
BEGIN
  IF p_actor_id IS NULL OR p_partnership_id IS NULL THEN
    RAISE EXCEPTION 'API-VALIDATION-001: Missing actor or partnership ID';
  END IF;

  -- uploadId is an operational correlation id, not item metadata: forward it to
  -- the notification payload (and therefore the worker) but never store it.
  v_metadata := coalesce(p_metadata, '{}'::jsonb);
  v_upload_id := nullif(btrim(coalesce(v_metadata ->> 'uploadId', '')), '');
  v_metadata := v_metadata - 'uploadId';

  v_prefix := 'uploads/' || p_partnership_id::text || '/';
  IF p_name IS NULL
     OR left(p_name, length(v_prefix)) <> v_prefix
     OR length(p_name) = length(v_prefix)
     OR position('/' IN substring(p_name FROM length(v_prefix) + 1)) > 0 THEN
    RAISE EXCEPTION 'AUTH-FAIL-004: Invalid storage key'
      USING ERRCODE = '42501';
  END IF;

  SELECT p.*
  INTO v_partnership
  FROM public.partnerships p
  WHERE p.id = p_partnership_id
    AND (p.user_id_1 = p_actor_id OR p.user_id_2 = p_actor_id)
    AND p.status IN ('accepted', 'cancelled')
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AUTH-FAIL-004: Partnership membership required'
      USING ERRCODE = '42501';
  END IF;

  v_partner_id := CASE
    WHEN v_partnership.user_id_1 = p_actor_id THEN v_partnership.user_id_2
    ELSE v_partnership.user_id_1
  END;

  INSERT INTO public.drive_items (
    partnership_id,
    type,
    name,
    original_name,
    mime_type,
    size,
    metadata
  )
  VALUES (
    p_partnership_id,
    p_type,
    p_name,
    p_original_name,
    p_mime_type,
    p_size,
    v_metadata
  )
  ON CONFLICT (name) DO UPDATE SET
    type = EXCLUDED.type,
    original_name = EXCLUDED.original_name,
    mime_type = EXCLUDED.mime_type,
    size = EXCLUDED.size,
    metadata = EXCLUDED.metadata
  WHERE public.drive_items.partnership_id = p_partnership_id
  RETURNING * INTO v_item;

  IF v_item.id IS NULL THEN
    RAISE EXCEPTION 'AUTH-FAIL-004: Drive item conflict outside partnership'
      USING ERRCODE = '42501';
  END IF;

  IF v_partnership.status = 'accepted' AND v_partner_id IS NOT NULL THEN
    SELECT NULLIF(btrim(up.display_name), '')
    INTO v_sender_name
    FROM public.user_profiles up
    WHERE up.user_id = p_actor_id;

    v_params := CASE
      WHEN v_sender_name IS NOT NULL THEN jsonb_build_object('partnerName', v_sender_name)
      ELSE '{}'::jsonb
    END;

    v_payload := jsonb_build_object(
      'senderId', p_actor_id,
      'notificationKey', 'driveItemAdded',
      'driveItemId', v_item.id,
      'partnershipId', p_partnership_id,
      'params', v_params
    );
    IF v_upload_id IS NOT NULL THEN
      v_payload := v_payload || jsonb_build_object('uploadId', v_upload_id);
    END IF;

    SELECT public.notification_outbox_enqueue(
      p_receiver_id => v_partner_id,
      p_sender_id => p_actor_id,
      p_type => 'partner',
      p_notification_key => 'driveItemAdded',
      p_payload => v_payload,
      p_idempotency_key => 'drive_item_added:' || v_item.id::text
    ) INTO v_enqueue;

    v_notification_enqueued := NOT (v_enqueue ->> 'deduplicated')::boolean;
    IF v_notification_enqueued THEN
      v_job_id := (v_enqueue -> 'job' ->> 'id')::bigint;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'item', to_jsonb(v_item),
    'notification_enqueued', v_notification_enqueued,
    'notification_job_id', v_job_id
  );
END;
$function$;

REVOKE ALL ON FUNCTION "public"."media_complete_drive_upload"(integer, integer, text, text, text, text, bigint, jsonb) FROM PUBLIC, "anon", "authenticated";
GRANT EXECUTE ON FUNCTION "public"."media_complete_drive_upload"(integer, integer, text, text, text, text, bigint, jsonb) TO "postgres", "service_role";
