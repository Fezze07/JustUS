CREATE VIEW "public"."v_drive_active_items" WITH (security_invoker=true) AS  SELECT d.id,
    d.partnership_id,
    d.name,
    d.original_name,
    d.type,
    d.size,
    d.created_at,
    d.updated_at,
    (EXISTS ( SELECT 1
           FROM public.favorites f
          WHERE ((f.item_id = d.id) AND (f.user_id = public.user_current_id())))) AS is_favorite,
    ( SELECT json_agg(json_build_object('user_id', r.user_id, 'emoji_char', e.emoji_char)) AS json_agg
           FROM (public.drive_item_reactions r
             JOIN public.emojis e ON ((e.id = r.emoji_id)))
          WHERE (r.item_id = d.id)) AS reactions,
    d.metadata
   FROM public.drive_items d
  WHERE public.partnership_is_member(d.partnership_id)
    AND d.deleted_at IS NULL;

REVOKE ALL PRIVILEGES ON TABLE "public"."v_drive_active_items" FROM PUBLIC, "anon", "authenticated";

GRANT SELECT ON TABLE "public"."v_drive_active_items" TO "authenticated";
