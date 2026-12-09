CREATE OR REPLACE FUNCTION public.emoji_is_valid (
  p_emoji text
)
  RETURNS boolean
  LANGUAGE plpgsql
  IMMUTABLE
  SET search_path TO 'public'
  AS $function$
DECLARE
  v_codes integer[];
  v_tokens text := '';
  v_code integer;
BEGIN
  IF p_emoji IS NULL OR p_emoji = '' OR char_length(p_emoji) > 64 THEN
    RETURN false;
  END IF;

  v_codes := ARRAY(
    SELECT ascii(c)
      FROM unnest(regexp_split_to_array(p_emoji, '')) AS c
  );

  FOREACH v_code IN ARRAY v_codes LOOP
    v_tokens := v_tokens || CASE
      WHEN v_code = 8205 THEN 'Z'
      WHEN v_code IN (65038, 65039) THEN 'V'
      WHEN v_code BETWEEN 127995 AND 127999 THEN 'M'
      WHEN v_code = 8419 THEN 'K'
      WHEN v_code BETWEEN 917536 AND 917631 THEN 'T'
      WHEN v_code BETWEEN 127462 AND 127487 THEN 'R'
      WHEN v_code IN (35, 42) OR v_code BETWEEN 48 AND 57 THEN 'D'
      WHEN v_code BETWEEN 126976 AND 129791 THEN 'B'
      WHEN v_code BETWEEN 8592 AND 8703 THEN 'B'
      WHEN v_code BETWEEN 8960 AND 9215 THEN 'B'
      WHEN v_code BETWEEN 9632 AND 9727 THEN 'B'
      WHEN v_code BETWEEN 9728 AND 10175 THEN 'B'
      WHEN v_code BETWEEN 11008 AND 11263 THEN 'B'
      WHEN v_code IN (
        169, 174, 8252, 8265, 8482, 8505, 9410, 10548, 10549,
        12336, 12349, 12951, 12953
      ) THEN 'B'
      ELSE 'X'
    END;
  END LOOP;

  RETURN v_tokens ~ '^(B[VMT]*(ZB[VMT]*)*|RR|DV?K)$';
END;
$function$;

REVOKE ALL ON FUNCTION "public"."emoji_is_valid"(text) FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION "public"."emoji_is_valid"(text) TO "authenticated", "postgres", "service_role";
