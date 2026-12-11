CREATE OR REPLACE FUNCTION public.drive_change_probe ()
  RETURNS TABLE (max_updated_at timestamp with time zone, item_count bigint)
  LANGUAGE sql
  STABLE
  SECURITY INVOKER
  SET search_path TO 'public'
  AS $function$
  -- Revalidation gate for the drive screen: ONE round trip instead of
  -- `select(updated_at) ... limit 1` + `count()`.
  --   * max(updated_at) -> detects inserts/updates since the client checkpoint,
  --                       including soft deletes (a tombstone's updated_at must
  --                       be visible or an offline delete is never revalidated)
  --   * count(*) FILTER (deleted_at IS NULL) -> the active gallery total, so
  --                       tombstones never inflate the Show-more/deletion gate
  -- Reads `drive_items` directly (RLS + the same partnership filter the view
  -- uses) so the probe never materializes the gallery view (LEFT JOIN +
  -- per-row EXISTS + json_agg of reactions), which the client never needs here.
  SELECT max(d.updated_at),
         count(*) FILTER (WHERE d.deleted_at IS NULL)::bigint
  FROM public.drive_items d
  WHERE public.partnership_is_member(d.partnership_id);
$function$;

REVOKE ALL ON FUNCTION public.drive_change_probe() FROM PUBLIC, "anon";

GRANT EXECUTE ON FUNCTION public.drive_change_probe() TO "authenticated", "postgres", "service_role";
