CREATE OR REPLACE FUNCTION public.partnership_accept (
  p_partnership_id integer
)
  RETURNS void
  LANGUAGE plpgsql
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_caller_id integer;
  v_target public.partnerships%ROWTYPE;
BEGIN
  v_caller_id := public.user_current_id();

  SELECT * INTO v_target
  FROM public.partnerships
  WHERE id = p_partnership_id;

  IF FOUND
     AND v_target.status = 'pending'
     AND v_target.user_id_2 = v_caller_id
     AND v_target.created_at >= now() - interval '30 days'
     AND private.partnership_active_conflict(
       p_partnership_id, v_target.user_id_1, v_target.user_id_2
     ) THEN
    RAISE EXCEPTION 'API-VALIDATION-012: A user may only be in one active partnership'
      USING ERRCODE = '42501';
  END IF;

  -- Revert to original behavior: only update status and anniversary_date
  UPDATE public.partnerships
  SET status = 'accepted', anniversary_date = current_date
  WHERE id = p_partnership_id
    AND user_id_2 = v_caller_id
    AND status = 'pending'
    AND created_at >= now() - interval '30 days';
END;
$function$;

REVOKE ALL ON FUNCTION "public"."partnership_accept"(integer) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."partnership_accept"(integer) TO "authenticated", "postgres", "service_role";
