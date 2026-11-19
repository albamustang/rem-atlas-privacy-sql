-- REM Atlas: exams for coding dream content levels 2-3, research methods levels 2-3 and sleep
-- disorders levels 1-3 (CLAUDE.md 8h). Run once in the Supabase SQL editor. Positions count from
-- 0, in the order of src/content/academy-quizzes.ts; `requires` is the level before.

insert into academy_quizzes (slug, advanced, answers, requires) values
  ('coding-characters', true, '{0}' /* answers withheld */, 'coding-dream-content'),
  ('coding-research', true, '{0}' /* answers withheld */, 'coding-characters'),
  ('research-designs', true, '{0}' /* answers withheld */, 'reading-dream-statistics'),
  ('research-replication', true, '{0}' /* answers withheld */, 'research-designs'),
  ('sleep-disorders-overview', true, '{0}' /* answers withheld */, null),
  ('sleep-paralysis', true, '{0}' /* answers withheld */, 'sleep-disorders-overview'),
  ('rem-behaviour-disorder', true, '{0}' /* answers withheld */, 'sleep-paralysis');
