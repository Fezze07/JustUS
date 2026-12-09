CREATE TABLE "public"."game_questions" (
  "id"             integer                  NOT NULL DEFAULT nextval('public.game_questions_id_seq'::regclass),
  "created_at"     timestamp with time zone DEFAULT now(),
  "partnership_id" integer,
  "question_code"  text,
  "status"         text                     DEFAULT 'pending'::text,
  "user_id_a"      integer,
  "user_id_b"      integer,
  CONSTRAINT "game_questions_pkey" PRIMARY KEY (id),
  CONSTRAINT "game_questions_partnership_id_fkey" FOREIGN KEY (partnership_id) REFERENCES public.partnerships(id) ON DELETE CASCADE,
  CONSTRAINT "game_questions_user_id_a_fkey" FOREIGN KEY (user_id_a) REFERENCES public.users(id) ON DELETE CASCADE,
  CONSTRAINT "game_questions_user_id_b_fkey" FOREIGN KEY (user_id_b) REFERENCES public.users(id) ON DELETE CASCADE
);

ALTER TABLE "public"."game_questions"
  ENABLE ROW LEVEL SECURITY;

ALTER SEQUENCE "public"."game_questions_id_seq" OWNED BY "public"."game_questions"."id";

CREATE INDEX idx_game_questions_partnership_id ON public.game_questions USING btree (partnership_id);

CREATE INDEX idx_game_questions_user_id_a ON public.game_questions USING btree (user_id_a);

CREATE INDEX idx_game_questions_user_id_b ON public.game_questions USING btree (user_id_b);

CREATE INDEX idx_game_questions_question_code ON public.game_questions USING btree (question_code);

CREATE UNIQUE INDEX idx_game_questions_one_active_per_partnership ON public.game_questions USING btree (partnership_id) WHERE (status IS DISTINCT FROM 'both_answered');

CREATE POLICY "game_questions_related_select" ON "public"."game_questions"
  FOR SELECT
  TO "authenticated"
  USING (public.partnership_is_member(partnership_id));

REVOKE ALL ON TABLE "public"."game_questions" FROM PUBLIC, "anon", "authenticated";
GRANT SELECT ON TABLE "public"."game_questions" TO "authenticated";
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."game_questions" TO "postgres", "service_role";
