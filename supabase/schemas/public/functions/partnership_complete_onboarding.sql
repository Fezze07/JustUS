CREATE OR REPLACE FUNCTION public.partnership_complete_onboarding (
  p_partnership_id integer,
  p_couple_emojis text,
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

  IF NOT EXISTS (
    SELECT 1
      FROM public.partnerships
     WHERE id = p_partnership_id
       AND status = 'accepted'
       AND (user_id_1 = v_caller_id OR user_id_2 = v_caller_id)
  ) THEN
    RAISE EXCEPTION 'API-VALIDATION-007: No active partnership found'
      USING ERRCODE = '42501';
  END IF;

  PERFORM public.partnership_update_couple_emojis(p_partnership_id, p_couple_emojis);
  PERFORM public.partnership_update_anniversary_date(p_partnership_id, p_anniversary_date);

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
END;
$function$;

REVOKE ALL ON FUNCTION "public"."partnership_complete_onboarding"(integer, text, date) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."partnership_complete_onboarding"(integer, text, date) TO "authenticated", "postgres", "service_role";
