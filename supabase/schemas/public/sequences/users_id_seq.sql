CREATE SEQUENCE "public"."users_id_seq" AS integer INCREMENT BY 1 MINVALUE 1 MAXVALUE 2147483647 START WITH 1 CACHE 1 NO CYCLE;

REVOKE ALL PRIVILEGES ON SEQUENCE "public"."users_id_seq" FROM PUBLIC, "anon", "authenticated";

GRANT SELECT, UPDATE, USAGE ON SEQUENCE "public"."users_id_seq" TO "postgres", "service_role";
