CREATE OR REPLACE FUNCTION public.profile_complete_onboarding (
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
  PERFORM public.profile_update_display_name(p_display_name);

  v_caller_id := public.user_current_id();

  UPDATE public.user_profiles
     SET profile_onboarding_completed_at = COALESCE(profile_onboarding_completed_at, now())
   WHERE user_id = v_caller_id;
END;
$function$;

REVOKE ALL ON FUNCTION "public"."profile_complete_onboarding"(text) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."profile_complete_onboarding"(text) TO "authenticated", "postgres", "service_role";
