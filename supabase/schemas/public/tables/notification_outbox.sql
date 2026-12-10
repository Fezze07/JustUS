CREATE TABLE "public"."notification_outbox" (
  "id"               bigint                   GENERATED ALWAYS AS IDENTITY NOT NULL,
  "receiver_id"      integer                  NOT NULL,
  "sender_id"        integer,
  "type"             text                     NOT NULL DEFAULT 'partner'::text,
  "notification_key" text                     NOT NULL,
  "payload"          jsonb                    NOT NULL DEFAULT '{}'::jsonb,
  "idempotency_key"  text,
  "status"           text                     NOT NULL DEFAULT 'pending'::text,
  "attempts"         integer                  NOT NULL DEFAULT 0,
  "max_attempts"     integer                  NOT NULL DEFAULT 5,
  "next_attempt_at"  timestamp with time zone NOT NULL DEFAULT now(),
  "locked_at"        timestamp with time zone,
  "locked_until"     timestamp with time zone,
  "locked_by"        text,
  "last_error"       text,
  "last_result"      jsonb,
  "sent_at"          timestamp with time zone,
  "exhausted_at"     timestamp with time zone,
  "created_at"       timestamp with time zone NOT NULL DEFAULT now(),
  "updated_at"       timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT "notification_outbox_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "notification_outbox_idempotency_key_key" UNIQUE ("idempotency_key"),
  CONSTRAINT "notification_outbox_receiver_id_fkey" FOREIGN KEY ("receiver_id") REFERENCES "public"."users"("id") ON DELETE CASCADE,
  CONSTRAINT "notification_outbox_sender_id_fkey" FOREIGN KEY ("sender_id") REFERENCES "public"."users"("id") ON DELETE SET NULL,
  CONSTRAINT "notification_outbox_status_check" CHECK ("status" = ANY (ARRAY['pending'::text, 'processing'::text, 'sent'::text, 'exhausted'::text])),
  CONSTRAINT "notification_outbox_attempts_check" CHECK ("attempts" >= 0),
  CONSTRAINT "notification_outbox_max_attempts_check" CHECK ("max_attempts" >= 1)
);

ALTER TABLE "public"."notification_outbox"
  ENABLE ROW LEVEL SECURITY;

CREATE INDEX idx_notification_outbox_claimable
  ON public.notification_outbox USING btree (next_attempt_at, id)
  WHERE (status = 'pending'::text);

CREATE INDEX idx_notification_outbox_processing_lease
  ON public.notification_outbox USING btree (locked_until)
  WHERE (status = 'processing'::text);

CREATE INDEX idx_notification_outbox_receiver_id
  ON public.notification_outbox USING btree (receiver_id);

CREATE INDEX idx_notification_outbox_answer_reminder
  ON public.notification_outbox USING btree (sender_id, created_at DESC)
  WHERE (notification_key = 'answerReminder'::text AND sender_id IS NOT NULL);

CREATE INDEX idx_notification_outbox_status_updated_at
  ON public.notification_outbox USING btree (status, updated_at);

CREATE TRIGGER update_notification_outbox_updated_at
  BEFORE UPDATE ON public.notification_outbox
  FOR EACH ROW
  EXECUTE FUNCTION public.util_update_updated_at();

CREATE POLICY "backend_only_notification_outbox" ON "public"."notification_outbox"
  FOR ALL
  TO "authenticated"
  USING (false)
  WITH CHECK (false);

REVOKE ALL ON TABLE "public"."notification_outbox" FROM PUBLIC, "anon", "authenticated";
GRANT ALL ON TABLE "public"."notification_outbox" TO "postgres", "service_role";
