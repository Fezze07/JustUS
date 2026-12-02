DROP FUNCTION IF EXISTS public.favorites_change_probe();

CREATE FUNCTION public.favorites_change_probe ()
  RETURNS TABLE (max_updated_at timestamp with time zone, item_count bigint)
  LANGUAGE sql
  STABLE
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
  -- Revalidation gate for the favorites screen: ONE round trip instead of
  -- separate timestamp/count requests.
  --   * max(created_at) -> detects favorite inserts/reinsertions
  --   * count(*)        -> detects removals, which max(created_at) can miss
  -- Reads `favorites` directly and filters through the view-equivalent
  -- partnership/item guards. RLS + SECURITY INVOKER keep the result self-scoped.
  SELECT max(f.created_at), count(*)::bigint
  FROM public.favorites f
  WHERE f.user_id = public.user_current_id()
    AND EXISTS (
      SELECT 1
      FROM public.drive_items d
      WHERE d.id = f.item_id
        AND public.partnership_is_member(d.partnership_id)
    );
$function$;

REVOKE ALL ON FUNCTION public.favorites_change_probe() FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION public.favorites_change_probe() TO "authenticated", "postgres", "service_role";
