-- REM Atlas: exams for the last Academy batch: dreams across the lifespan, dreams and emotion,
-- dreams in history and culture, and sleep and memory, levels 1-3 each (CLAUDE.md 8h). Run once
-- in the Supabase SQL editor. Positions count from 0, in the order of src/content/academy-quizzes.ts;
-- `requires` is the level before.

insert into academy_quizzes (slug, advanced, answers, requires) values
  ('children-dreams', true, '{0}' /* answers withheld */, null),
  ('dreams-and-ageing', true, '{0}' /* answers withheld */, 'children-dreams'),
  ('lifespan-research', true, '{0}' /* answers withheld */, 'dreams-and-ageing'),
  ('dream-emotions', true, '{0}' /* answers withheld */, null),
  ('stress-and-dreams', true, '{0}' /* answers withheld */, 'dream-emotions'),
  ('dreams-mental-health', true, '{0}' /* answers withheld */, 'stress-and-dreams'),
  ('dreams-in-history', true, '{0}' /* answers withheld */, null),
  ('dreams-across-cultures', true, '{0}' /* answers withheld */, 'dreams-in-history'),
  ('culture-evidence', true, '{0}' /* answers withheld */, 'dreams-across-cultures'),
  ('sleep-memory-basics', true, '{0}' /* answers withheld */, null),
  ('memory-consolidation', true, '{0}' /* answers withheld */, 'sleep-memory-basics'),
  ('dreams-and-memory', true, '{0}' /* answers withheld */, 'memory-consolidation');
