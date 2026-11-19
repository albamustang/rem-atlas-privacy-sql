-- REM Atlas: exams for nightmares levels 2–3 and sleep science levels 1–3 (CLAUDE.md 8h).
-- Run once in the Supabase SQL editor. Positions count from 0, in the order of
-- src/content/academy-quizzes.ts; `requires` is the level before. Keep the two in step.

insert into academy_quizzes (slug, advanced, answers, requires) values
  ('nightmare-disorder', true, '{0}' /* answers withheld */, 'nightmares'),
  ('nightmares-research', true, '{0}' /* answers withheld */, 'nightmare-disorder'),
  ('sleep-stages', true, '{0}' /* answers withheld */, null),
  ('sleep-regulation', true, '{0}' /* answers withheld */, 'sleep-stages'),
  ('measuring-sleep', true, '{0}' /* answers withheld */, 'sleep-regulation');
