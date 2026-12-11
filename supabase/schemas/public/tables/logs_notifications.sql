CREATE TABLE "public"."logs_notifications" (
  "id"         integer                  NOT NULL DEFAULT nextval('public.notifications_logs_id_seq'::regclass),
  "type"       character varying(50),
  "created_at" timestamp with time zone DEFAULT now(),
  "user_id"    integer,
  "status"     text,
  CONSTRAINT "notifications_logs_pkey" PRIMARY KEY (id),
  CONSTRAINT "logs_notifications_user_id_fkey" FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE SET NULL
);

ALTER TABLE "public"."logs_notifications"
  ENABLE ROW LEVEL SECURITY;

ALTER SEQUENCE "public"."notifications_logs_id_seq" OWNED BY "public"."logs_notifications"."id";

CREATE INDEX idx_logs_notifications_created_at ON public.logs_notifications USING btree (created_at);

CREATE INDEX idx_logs_notifications_user_id ON public.logs_notifications USING btree (user_id);

REVOKE ALL PRIVILEGES ON TABLE "public"."logs_notifications" FROM PUBLIC, "anon", "authenticated", "service_role";

GRANT DELETE, INSERT, SELECT ON TABLE "public"."logs_notifications" TO "service_role";
