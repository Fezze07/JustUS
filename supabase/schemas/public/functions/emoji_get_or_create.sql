CREATE OR REPLACE FUNCTION public.emoji_get_or_create (
  p_emoji_char text
)
  RETURNS bigint
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_emoji_id bigint;
BEGIN
  IF NOT public.emoji_is_valid(p_emoji_char) THEN
    RAISE EXCEPTION 'API-VALIDATION-001: Invalid emoji character'
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.emojis (emoji_char) VALUES (p_emoji_char)
  ON CONFLICT (emoji_char) DO NOTHING
  RETURNING id INTO v_emoji_id;

  IF v_emoji_id IS NULL THEN
    SELECT id INTO v_emoji_id FROM public.emojis WHERE emoji_char = p_emoji_char;
  END IF;

  RETURN v_emoji_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.emoji_get_or_create(text) FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION public.emoji_get_or_create(text) TO "authenticated", "postgres", "service_role";
