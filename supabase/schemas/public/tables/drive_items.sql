CREATE TABLE "public"."drive_items" (
  "id"             integer                  NOT NULL DEFAULT nextval('public.drive_items_id_seq'::regclass),
  "type"           character varying(50)    NOT NULL,
  "name"           text                     NOT NULL,
  "original_name"  text,
  "mime_type"      character varying(100),
  "size"           bigint,
  "metadata"       jsonb,
  "created_at"     timestamp with time zone NOT NULL DEFAULT now(),
  "updated_at"     timestamp with time zone DEFAULT now(),
  "deleted_at"     timestamp with time zone,
  "partnership_id" integer,
  CONSTRAINT "drive_items_name_key" UNIQUE (name),
  CONSTRAINT "drive_items_pkey" PRIMARY KEY (id),
  CONSTRAINT "drive_items_partnership_id_fkey" FOREIGN KEY (partnership_id) REFERENCES public.partnerships(id) ON DELETE CASCADE
);

ALTER TABLE "public"."drive_items"
  ENABLE ROW LEVEL SECURITY;

ALTER SEQUENCE "public"."drive_items_id_seq" OWNED BY "public"."drive_items"."id";

CREATE INDEX idx_drive_items_partnership_id ON public.drive_items USING btree (partnership_id);

CREATE TRIGGER set_public_drive_items_updated_at
  BEFORE UPDATE ON public.drive_items
  FOR EACH ROW
  EXECUTE FUNCTION public.util_set_updated_at();

CREATE POLICY "drive_items_related_select" ON "public"."drive_items"
  FOR SELECT
  TO "authenticated"
  USING (public.partnership_is_member(partnership_id));

REVOKE ALL ON TABLE "public"."drive_items" FROM PUBLIC, "anon", "authenticated";
GRANT SELECT ON TABLE "public"."drive_items" TO "authenticated";
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."drive_items" TO "postgres", "service_role";
