CREATE TABLE "public"."user_profiles" (
  "user_id"          integer                  NOT NULL,
  "display_name"     text,
  "profile_pic_url"  text,
  "created_at"       timestamp with time zone DEFAULT now(),
  "updated_at"       timestamp with time zone DEFAULT now(),
  "partnership_code" text,
  "profile_onboarding_completed_at" timestamp with time zone DEFAULT NULL,
  CONSTRAINT "user_profiles_partnership_code_key" UNIQUE (partnership_code),
  CONSTRAINT "user_profiles_pkey" PRIMARY KEY (user_id),
  CONSTRAINT "user_profiles_user_id_fkey" FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE
);

ALTER TABLE "public"."user_profiles"
  ENABLE ROW LEVEL SECURITY;

CREATE TRIGGER set_public_user_profiles_updated_at
  BEFORE UPDATE ON public.user_profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.util_set_updated_at();

CREATE POLICY "profiles_insert_self" ON "public"."user_profiles"
  FOR INSERT
  TO "authenticated"
  WITH CHECK ((user_id = public.user_current_id()));

CREATE POLICY "profiles_select_self_or_partner" ON "public"."user_profiles"
  FOR SELECT
  TO "authenticated"
  USING (((user_id = public.user_current_id()) OR private.is_related_user(user_id)));

CREATE POLICY "profiles_update_self" ON "public"."user_profiles"
  FOR UPDATE
  TO "authenticated"
  USING ((user_id = public.user_current_id()))
  WITH CHECK ((user_id = public.user_current_id()));

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."user_profiles" TO "anon", "authenticated", "postgres", "service_role";

REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE "public"."user_profiles" FROM "anon", "authenticated";

REVOKE UPDATE ON TABLE "public"."user_profiles" FROM "anon", "authenticated";

GRANT UPDATE (display_name, profile_pic_url) ON TABLE "public"."user_profiles" TO "authenticated";
