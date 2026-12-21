CREATE OR REPLACE FUNCTION private.profile_stamp_onboarding()
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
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
     SET profile_onboarding_completed_at = COALESCE(profile_onboarding_completed_at, now())
   WHERE user_id = v_caller_id;
END;
$function$;

REVOKE ALL ON FUNCTION "private"."profile_stamp_onboarding"() FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "private"."profile_stamp_onboarding"() TO "authenticated", "postgres", "service_role";
