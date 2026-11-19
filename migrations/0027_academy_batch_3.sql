-- REM Atlas: exams for dream recall, theories of dreaming and the neuroscience of dreaming,
-- levels 1-3 each (CLAUDE.md 8h). Run once in the Supabase SQL editor. Positions count from 0,
-- in the order of src/content/academy-quizzes.ts; `requires` is the level before.

insert into academy_quizzes (slug, advanced, answers, requires) values
  ('recall-basics', true, '{0}' /* answers withheld */, null),
  ('recall-variation', true, '{0}' /* answers withheld */, 'recall-basics'),
  ('recall-research', true, '{0}' /* answers withheld */, 'recall-variation'),
  ('theories-overview', true, '{0}' /* answers withheld */, null),
  ('theories-evidence', true, '{0}' /* answers withheld */, 'theories-overview'),
  ('theories-debates', true, '{0}' /* answers withheld */, 'theories-evidence'),
  ('brain-basics', true, '{0}' /* answers withheld */, null),
  ('brain-methods', true, '{0}' /* answers withheld */, 'brain-basics'),
  ('brain-frontiers', true, '{0}' /* answers withheld */, 'brain-methods');
