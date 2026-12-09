CREATE SEQUENCE "public"."notifications_logs_id_seq" AS integer INCREMENT BY 1 MINVALUE 1 MAXVALUE 2147483647 START WITH 1 CACHE 1 NO CYCLE;

REVOKE SELECT, UPDATE, USAGE ON SEQUENCE "public"."notifications_logs_id_seq" FROM PUBLIC, "anon", "authenticated", "service_role";

GRANT USAGE ON SEQUENCE "public"."notifications_logs_id_seq" TO "service_role";
