CREATE OR REPLACE FUNCTION public.profile_update_display_name (
  p_display_name text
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

  UPDATE public.user_profiles
     SET display_name = p_display_name
   WHERE user_id = v_caller_id;
END;
$function$;

REVOKE ALL ON FUNCTION "public"."profile_update_display_name"(text) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."profile_update_display_name"(text) TO "authenticated", "postgres", "service_role";
