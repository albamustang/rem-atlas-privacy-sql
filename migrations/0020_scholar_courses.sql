-- REM Atlas: answer keys for three more Scholar course exams (CLAUDE.md section 8h).
-- Run once in the Supabase SQL editor. Positions count from 0, in the order of
-- src/content/academy-quizzes.ts. Keep the two in step.

insert into academy_quizzes (slug, advanced, answers) values
  ('reading-dream-statistics', true, '{0}' /* answers withheld */),
  ('lucid-dreaming-programme', true, '{0}' /* answers withheld */),
  ('nightmares', true, '{0}' /* answers withheld */);
