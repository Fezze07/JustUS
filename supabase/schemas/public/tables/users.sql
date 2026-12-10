CREATE TABLE "public"."users" (
  "id"         integer                  NOT NULL DEFAULT nextval('public.users_id_seq'::regclass),
  "email"      character varying(255),
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "auth_id"    uuid,
  CONSTRAINT "users_auth_id_key" UNIQUE (auth_id),
  CONSTRAINT "users_auth_id_fkey" FOREIGN KEY (auth_id) REFERENCES auth.users(id) ON DELETE CASCADE,
  CONSTRAINT "users_email_key" UNIQUE (email),
  CONSTRAINT "users_pkey" PRIMARY KEY (id)
);

ALTER TABLE "public"."users"
  ENABLE ROW LEVEL SECURITY;

ALTER SEQUENCE "public"."users_id_seq" OWNED BY "public"."users"."id";

CREATE TRIGGER set_public_users_updated_at
  BEFORE UPDATE ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.util_set_updated_at();

CREATE TRIGGER guard_public_users_identity
  BEFORE UPDATE ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.users_guard_identity();

CREATE POLICY "users_insert_service_role" ON "public"."users"
  FOR INSERT
  TO "service_role"
  WITH CHECK (true);

CREATE POLICY "users_select_self" ON "public"."users"
  FOR SELECT
  TO "authenticated"
  USING ((auth_id = ( SELECT auth.uid() AS uid)));

REVOKE ALL PRIVILEGES ON TABLE "public"."users" FROM PUBLIC, "anon", "authenticated";

GRANT SELECT ON TABLE "public"."users" TO "anon", "authenticated";

COMMENT ON COLUMN "public"."users"."auth_id" IS 'References auth.users(id)';
