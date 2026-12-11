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
  --   * max(created_at) -> detects favorite inserts/reinsertions; it still
  --                        includes favorites whose item is now a tombstone,
  --                        matching the previous behavior
  --   * count(*) FILTER (deleted_at IS NULL) -> only favorites whose item is
  --                        still active, matching v_drive_active_items
  -- Reads `favorites` joined to `drive_items` and filters through the
  -- partnership membership guard. RLS + SECURITY INVOKER keep the result
  -- self-scoped.
  SELECT max(f.created_at),
         count(*) FILTER (WHERE d.deleted_at IS NULL)::bigint
  FROM public.favorites f
  JOIN public.drive_items d ON d.id = f.item_id
  WHERE f.user_id = public.user_current_id()
    AND public.partnership_is_member(d.partnership_id);
$function$;

REVOKE ALL ON FUNCTION public.favorites_change_probe() FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION public.favorites_change_probe() TO "authenticated", "postgres", "service_role";
