CREATE OR REPLACE FUNCTION private.partnership_active_conflict (
  p_partnership_id integer,
  p_user_id_1 integer,
  p_user_id_2 integer
)
  RETURNS boolean
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO 'public'
  AS $function$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('public.partnerships'), least(p_user_id_1, p_user_id_2));
  PERFORM pg_advisory_xact_lock(hashtext('public.partnerships'), greatest(p_user_id_1, p_user_id_2));

  RETURN EXISTS (
    SELECT 1
    FROM public.partnerships p
    WHERE p.id <> p_partnership_id
      AND p.status IN ('accepted', 'cancelled')
      AND (
        p.user_id_1 = p_user_id_1
        OR p.user_id_2 = p_user_id_1
        OR p.user_id_1 = p_user_id_2
        OR p.user_id_2 = p_user_id_2
      )
  );
END;
$function$;

GRANT EXECUTE ON FUNCTION "private"."partnership_active_conflict"(integer, integer, integer) TO "authenticated", "postgres";

REVOKE ALL ON FUNCTION "private"."partnership_active_conflict"(integer, integer, integer) FROM PUBLIC;
