CREATE TABLE "public"."logs_api_errors" (
  "id"         bigint                   GENERATED ALWAYS AS IDENTITY (SEQUENCE NAME "public"."api_error_logs_id_seq") NOT NULL,
  "request_id" uuid,
  "path"       text,
  "method"     text,
  "error_json" jsonb,
  "created_at" timestamp with time zone NOT NULL DEFAULT now(),
  "device_id"  bigint,
  CONSTRAINT "api_error_logs_pkey" PRIMARY KEY (id),
  CONSTRAINT "logs_api_errors_device_id_fkey" FOREIGN KEY (device_id) REFERENCES public.user_devices(id) ON DELETE SET NULL
);

ALTER TABLE "public"."logs_api_errors"
  ENABLE ROW LEVEL SECURITY;

CREATE INDEX idx_logs_api_errors_created_at ON public.logs_api_errors USING btree (created_at);

CREATE INDEX idx_logs_api_errors_device_id ON public.logs_api_errors USING btree (device_id);

CREATE POLICY "backend_only_error_logs" ON "public"."logs_api_errors"
  FOR ALL
  TO "authenticated"
  USING (false)
  WITH CHECK (false);

REVOKE ALL PRIVILEGES ON TABLE "public"."logs_api_errors" FROM PUBLIC, "anon", "authenticated", "service_role";

GRANT DELETE, INSERT, SELECT ON TABLE "public"."logs_api_errors" TO "service_role";
