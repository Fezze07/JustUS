CREATE OR REPLACE FUNCTION private.partnership_stamp_onboarding (
  p_partnership_id integer
)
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

  UPDATE public.partnerships
     SET couple_onboarding_user_1_completed_at = CASE
           WHEN user_id_1 = v_caller_id
             THEN COALESCE(couple_onboarding_user_1_completed_at, now())
           ELSE couple_onboarding_user_1_completed_at
         END,
         couple_onboarding_user_2_completed_at = CASE
           WHEN user_id_2 = v_caller_id
             THEN COALESCE(couple_onboarding_user_2_completed_at, now())
           ELSE couple_onboarding_user_2_completed_at
         END
   WHERE id = p_partnership_id
     AND status = 'accepted'
     AND (user_id_1 = v_caller_id OR user_id_2 = v_caller_id);

  IF NOT FOUND THEN
    RAISE EXCEPTION 'API-VALIDATION-007: No active partnership found'
      USING ERRCODE = '42501';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION "private"."partnership_stamp_onboarding"(integer) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "private"."partnership_stamp_onboarding"(integer) TO "authenticated", "postgres", "service_role";
