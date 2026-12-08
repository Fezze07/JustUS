CREATE OR REPLACE FUNCTION public.partnership_request (
  partner_email      text,
  partner_code       text,
  override_sender_id integer DEFAULT NULL::integer
)
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_partner_id integer;
  v_current_user_id integer;
  v_partnership_id integer;
BEGIN
  IF override_sender_id IS NOT NULL THEN
    v_current_user_id := override_sender_id;
  ELSE
    v_current_user_id := public.user_current_id();
  END IF;

  IF v_current_user_id IS NULL THEN
    RAISE EXCEPTION 'API-VALIDATION-003: User not authenticated or invalid ID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('public.partnerships'), v_current_user_id);

  DELETE FROM public.partnerships
  WHERE (user_id_1 = v_current_user_id OR user_id_2 = v_current_user_id)
    AND status = 'pending'
    AND created_at < now() - interval '30 days';

  IF EXISTS (SELECT 1 FROM public.partnerships WHERE (user_id_1 = v_current_user_id OR user_id_2 = v_current_user_id) AND status IN ('pending', 'accepted', 'cancelled')) THEN
    RAISE EXCEPTION 'API-VALIDATION-004: Partnership request already exists';
  END IF;

  SELECT u.id INTO v_partner_id 
  FROM public.users u
  JOIN public.user_profiles up ON u.id = up.user_id
  WHERE lower(btrim(u.email)) = lower(btrim(partner_email))
    AND up.partnership_code = upper(btrim(partner_code));

  IF v_partner_id IS NULL THEN
    RAISE EXCEPTION 'API-VALIDATION-005: Invalid partner email or code';
  END IF;

  IF v_partner_id = v_current_user_id THEN
    RAISE EXCEPTION 'API-VALIDATION-006: Cannot invite yourself';
  END IF;

  -- A paired or frozen recipient can never accept a new request. Pending is
  -- excluded: receiving several invitations at once stays legitimate.
  IF EXISTS (SELECT 1 FROM public.partnerships WHERE (user_id_1 = v_partner_id OR user_id_2 = v_partner_id) AND status IN ('accepted', 'cancelled')) THEN
    RAISE EXCEPTION 'API-VALIDATION-004: The recipient already has a partnership';
  END IF;

  INSERT INTO public.partnerships (user_id_1, user_id_2, status)
  VALUES (v_current_user_id, v_partner_id, 'pending')
  RETURNING id INTO v_partnership_id;

  RETURN v_partnership_id;
END;
$function$;

REVOKE ALL ON FUNCTION "public"."partnership_request"(text, text, integer) FROM PUBLIC, "anon", "authenticated";
GRANT EXECUTE ON FUNCTION "public"."partnership_request"(text, text, integer) TO "postgres", "service_role";

