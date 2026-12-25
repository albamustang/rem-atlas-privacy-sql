-- 0104: every Academy exam's options shuffled. Both sets of answers are withheld here, so this copy
-- shows the method only: it stops unless every exam's current key is the one expected.
do $$
declare wrong text; total int;
begin
  create temp table k (slug text primary key, was int[], now_is int[]) on commit drop;
  insert into k values
    ('body-clock-basics', '{0}' /* withheld */, '{0}' /* withheld */),
    ('brain-basics', '{0}' /* withheld */, '{0}' /* withheld */),
    ('brain-frontiers', '{0}' /* withheld */, '{0}' /* withheld */),
    ('brain-methods', '{0}' /* withheld */, '{0}' /* withheld */),
    ('children-dreams', '{0}' /* withheld */, '{0}' /* withheld */),
    ('coding-characters', '{0}' /* withheld */, '{0}' /* withheld */),
    ('coding-dream-content', '{0}' /* withheld */, '{0}' /* withheld */),
    ('coding-research', '{0}' /* withheld */, '{0}' /* withheld */),
    ('culture-evidence', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dream-emotions', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dream-telepathy-experiments', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dreams-across-cultures', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dreams-and-ageing', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dreams-and-memory', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dreams-in-history', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dreams-mental-health', '{0}' /* withheld */, '{0}' /* withheld */),
    ('dreams-that-came-true', '{0}' /* withheld */, '{0}' /* withheld */),
    ('larks-owls-social-jetlag', '{0}' /* withheld */, '{0}' /* withheld */),
    ('lifespan-research', '{0}' /* withheld */, '{0}' /* withheld */),
    ('lucid-dreaming', '{0}' /* withheld */, '{0}' /* withheld */),
    ('lucid-dreaming-basics', '{0}' /* withheld */, '{0}' /* withheld */),
    ('lucid-dreaming-programme', '{0}' /* withheld */, '{0}' /* withheld */),
    ('lucid-dreaming-research', '{0}' /* withheld */, '{0}' /* withheld */),
    ('mall-world', '{0}' /* withheld */, '{0}' /* withheld */),
    ('measuring-sleep', '{0}' /* withheld */, '{0}' /* withheld */),
    ('memory-consolidation', '{0}' /* withheld */, '{0}' /* withheld */),
    ('naps-and-measuring-clocks', '{0}' /* withheld */, '{0}' /* withheld */),
    ('nightmare-disorder', '{0}' /* withheld */, '{0}' /* withheld */),
    ('nightmares', '{0}' /* withheld */, '{0}' /* withheld */),
    ('nightmares-research', '{0}' /* withheld */, '{0}' /* withheld */),
    ('reading-dream-statistics', '{0}' /* withheld */, '{0}' /* withheld */),
    ('reading-the-evidence', '{0}' /* withheld */, '{0}' /* withheld */),
    ('recall-basics', '{0}' /* withheld */, '{0}' /* withheld */),
    ('recall-research', '{0}' /* withheld */, '{0}' /* withheld */),
    ('recall-variation', '{0}' /* withheld */, '{0}' /* withheld */),
    ('rem-behaviour-disorder', '{0}' /* withheld */, '{0}' /* withheld */),
    ('remembering-dreams', '{0}' /* withheld */, '{0}' /* withheld */),
    ('research-designs', '{0}' /* withheld */, '{0}' /* withheld */),
    ('research-replication', '{0}' /* withheld */, '{0}' /* withheld */),
    ('sleep-disorders-overview', '{0}' /* withheld */, '{0}' /* withheld */),
    ('sleep-memory-basics', '{0}' /* withheld */, '{0}' /* withheld */),
    ('sleep-paralysis', '{0}' /* withheld */, '{0}' /* withheld */),
    ('sleep-regulation', '{0}' /* withheld */, '{0}' /* withheld */),
    ('sleep-stages', '{0}' /* withheld */, '{0}' /* withheld */),
    ('sleeping-better', '{0}' /* withheld */, '{0}' /* withheld */),
    ('stress-and-dreams', '{0}' /* withheld */, '{0}' /* withheld */),
    ('theories-debates', '{0}' /* withheld */, '{0}' /* withheld */),
    ('theories-evidence', '{0}' /* withheld */, '{0}' /* withheld */),
    ('theories-overview', '{0}' /* withheld */, '{0}' /* withheld */),
    ('what-dreams-are', '{0}' /* withheld */, '{0}' /* withheld */);
  select count(*) into total from public.academy_quizzes;
  select string_agg(coalesce(q.slug, k.slug), ', ') into wrong
    from public.academy_quizzes q full join k on k.slug = q.slug
    where q.slug is null or k.slug is null or (q.answers <> k.was and q.answers <> k.now_is);
  if wrong is not null or total <> 50 then raise exception 'nothing changed: check these exams: %', wrong; end if;
  update public.academy_quizzes q set answers = k.now_is from k where k.slug = q.slug;
end $$;
