CREATE OR REPLACE FUNCTION public.profile_complete_onboarding (
  p_display_name text
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
BEGIN
  PERFORM public.profile_update_display_name(p_display_name);

  PERFORM private.profile_stamp_onboarding();
END;
$function$;

REVOKE ALL ON FUNCTION "public"."profile_complete_onboarding"(text) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."profile_complete_onboarding"(text) TO "authenticated", "postgres", "service_role";
