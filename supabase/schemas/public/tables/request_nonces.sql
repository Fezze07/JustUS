CREATE TABLE "public"."request_nonces" (
  "id"         bigint                   GENERATED ALWAYS AS IDENTITY NOT NULL,
  "nonce"      text                     NOT NULL,
  "namespace"  text                     NOT NULL,
  "user_id"    integer,
  "created_at" timestamp with time zone NOT NULL DEFAULT now(),
  "expires_at" timestamp with time zone NOT NULL,
  CONSTRAINT "request_nonces_nonce_key" UNIQUE (nonce),
  CONSTRAINT "request_nonces_pkey" PRIMARY KEY (id)
);

ALTER TABLE "public"."request_nonces"
  ENABLE ROW LEVEL SECURITY;

CREATE INDEX idx_request_nonces_expires_at ON public.request_nonces USING btree (expires_at);

CREATE POLICY "backend_only_request_nonces" ON "public"."request_nonces"
  FOR ALL
  TO "authenticated"
  USING (false)
  WITH CHECK (false);

REVOKE ALL PRIVILEGES ON TABLE "public"."request_nonces" FROM PUBLIC, "anon", "authenticated", "service_role";

GRANT DELETE, INSERT, SELECT ON TABLE "public"."request_nonces" TO "service_role";
