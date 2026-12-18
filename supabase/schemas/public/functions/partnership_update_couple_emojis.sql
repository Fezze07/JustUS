CREATE OR REPLACE FUNCTION public.partnership_update_couple_emojis (
  p_partnership_id integer,
  p_couple_emojis text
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
     SET couple_emojis = p_couple_emojis
   WHERE id = p_partnership_id
     AND status = 'accepted'
     AND (user_id_1 = v_caller_id OR user_id_2 = v_caller_id);

  IF NOT FOUND THEN
    RAISE EXCEPTION 'API-VALIDATION-007: No active partnership found'
      USING ERRCODE = '42501';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION "public"."partnership_update_couple_emojis"(integer, text) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."partnership_update_couple_emojis"(integer, text) TO "authenticated", "postgres", "service_role";
