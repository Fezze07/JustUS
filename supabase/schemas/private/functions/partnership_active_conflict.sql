CREATE OR REPLACE FUNCTION private.partnership_active_conflict (
  p_partnership_id integer,
  p_user_id_1 integer,
  p_user_id_2 integer
)
  RETURNS boolean
  LANGUAGE sql
  STABLE
  SECURITY DEFINER
  SET search_path TO 'public'
  AS $function$
  select exists (
    select 1
    from public.partnerships p
    where p.id <> p_partnership_id
      and p.status in ('accepted', 'cancelled')
      and (
        p.user_id_1 = p_user_id_1
        or p.user_id_2 = p_user_id_1
        or p.user_id_1 = p_user_id_2
        or p.user_id_2 = p_user_id_2
      )
  );
$function$;

GRANT EXECUTE ON FUNCTION "private"."partnership_active_conflict"(integer, integer, integer) TO "authenticated", "postgres";

REVOKE ALL ON FUNCTION "private"."partnership_active_conflict"(integer, integer, integer) FROM PUBLIC;
