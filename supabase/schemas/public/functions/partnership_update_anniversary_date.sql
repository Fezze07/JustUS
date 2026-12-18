CREATE OR REPLACE FUNCTION public.partnership_update_anniversary_date (
  p_partnership_id integer,
  p_anniversary_date date
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_caller_id integer;
BEGIN
  v_caller_id := public.user_current_id();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'API-VALIDATION-003: User not authenticated or invalid ID'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.partnerships
     SET anniversary_date = p_anniversary_date
   WHERE id = p_partnership_id
     AND status = 'accepted'
     AND (user_id_1 = v_caller_id OR user_id_2 = v_caller_id);

  IF NOT FOUND THEN
    RAISE EXCEPTION 'API-VALIDATION-007: No active partnership found'
      USING ERRCODE = '42501';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION "public"."partnership_update_anniversary_date"(integer, date) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."partnership_update_anniversary_date"(integer, date) TO "authenticated", "postgres", "service_role";
