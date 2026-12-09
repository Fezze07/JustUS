DROP FUNCTION IF EXISTS public.mood_set(text);

CREATE OR REPLACE FUNCTION public.mood_set (
  p_emoji_char text
)
  RETURNS public.moods
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_uid integer;
  v_emoji_id bigint;
  v_partnership_id integer;
  v_mood public.moods;
BEGIN
  v_uid := public.user_current_id();
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'API-VALIDATION-003: User not authenticated or invalid ID'
      USING ERRCODE = '42501';
  END IF;

  v_emoji_id := public.emoji_get_or_create(p_emoji_char);
  SELECT id INTO v_partnership_id
    FROM public.partnerships
   WHERE status = 'accepted'
     AND (user_id_1 = v_uid OR user_id_2 = v_uid)
   LIMIT 1;
  INSERT INTO public.moods (user_id, mood_type_id, partnership_id)
    VALUES (v_uid, v_emoji_id, v_partnership_id)
    RETURNING * INTO v_mood;
  RETURN v_mood;
END;
$function$;

REVOKE ALL ON FUNCTION public.mood_set(text) FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION public.mood_set(text) TO "authenticated", "postgres", "service_role";
