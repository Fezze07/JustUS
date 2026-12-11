CREATE VIEW "public"."v_drive_deleted_items" WITH (security_invoker=true) AS  SELECT d.id,
    d.partnership_id,
    d.name,
    d.metadata,
    d.updated_at,
    d.deleted_at
   FROM public.drive_items d
  WHERE public.partnership_is_member(d.partnership_id)
    AND d.deleted_at IS NOT NULL;

REVOKE ALL PRIVILEGES ON TABLE "public"."v_drive_deleted_items" FROM PUBLIC, "anon", "authenticated";

GRANT SELECT ON TABLE "public"."v_drive_deleted_items" TO "authenticated";
