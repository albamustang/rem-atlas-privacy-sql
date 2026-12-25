-- 0085: per-dream "count this dream on the atlas" switch (asked on Bluesky, 27 Nov).
-- On by default. Off = the dream stays in the person's own journal only: left out of the map,
-- timeline, at-a-glance, profile comparisons and research counts. The public feed is a separate
-- choice (public/private) and is unchanged. Each function below is its latest version, unchanged
-- except that it reads only dreams left on the atlas.
alter table public.dreams add column if not exists on_atlas boolean not null default true;

create or replace function public.atlas_counts(p_from date, p_to date, p_keyword text default null)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with win as (
    select d.user_id, d.dream_date, d.keywords, d.city_id, c.country
    from (select * from public.dreams where on_atlas) d
    left join public.cities c on c.id = d.city_id
    where d.dream_date <= coalesce(p_to, current_date)
      and (p_from is null or d.dream_date >= p_from)
  ),
  -- Keywords mentioned by at least 3 people in the window.
  kw as (
    select u.k as keyword, count(*) as dreams
    from win w
    cross join lateral (select distinct k from unnest(w.keywords) as k) u
    group by u.k
    having count(distinct w.user_id) >= 3
  ),
  allowed as (
    select p_keyword is null or exists (select 1 from kw where kw.keyword = p_keyword) as ok
  ),
  hit as (
    select w.* from win w, allowed a
    where a.ok and (p_keyword is null or p_keyword = any (w.keywords))
  ),
  -- Cities with dreams from at least 3 people...
  city_groups as (
    select h.city_id, count(*) as dreams
    from hit h
    where h.city_id is not null
    group by h.city_id
    having count(distinct h.user_id) >= 3
  ),
  -- ...and the rest grouped by country, again only with at least 3 people.
  country_groups as (
    select h.country, count(*) as dreams
    from hit h
    where h.country is not null and h.city_id not in (select g.city_id from city_groups g)
    group by h.country
    having count(distinct h.user_id) >= 3
  ),
  places as (
    select 'city' as level, c.name, c.region, c.country, c.lat, c.lon, g.dreams,
      (select count(*) from win w where w.city_id = g.city_id) as place_total
    from city_groups g
    join public.cities c on c.id = g.city_id
    union all
    -- A country group sits at the population-weighted middle of the country's cities, so its
    -- position says nothing about where in the country the dreamers are.
    select 'country', null, null, g.country, ctr.lat, ctr.lon, g.dreams,
      (select count(*) from win w where w.country = g.country and w.city_id not in (select cg.city_id from city_groups cg))
    from country_groups g
    cross join lateral (
      select sum(c.lat * greatest(c.population, 1)) / sum(greatest(c.population, 1)) as lat,
             sum(c.lon * greatest(c.population, 1)) / sum(greatest(c.population, 1)) as lon
      from public.cities c
      where c.country = g.country
    ) ctr
  ),
  -- The keyword's share of all dreams in the window.
  overall as (
    select (select count(*) from hit)::numeric / nullif((select count(*) from win), 0) as share
  )
  select jsonb_build_object(
    'dreams', (select count(*) from win),
    'cities', (select count(distinct city_id) from win),
    'nights', (select count(distinct dream_date) from win),
    'keyword_shown', (select ok from allowed),
    'matching', (select count(*) from hit),
    'keywords', coalesce(
      (select jsonb_agg(jsonb_build_object('keyword', keyword, 'dreams', dreams) order by dreams desc, keyword) from kw),
      '[]'::jsonb),
    'places', coalesce(
      (select jsonb_agg(jsonb_build_object(
         'level', level, 'name', name, 'region', region, 'country', country, 'lat', lat, 'lon', lon, 'dreams', dreams,
         -- Lift: 1 = as common here as everywhere. Pulled towards 1 by 20 imaginary average dreams,
         -- and left out for small samples. Rounded, and the place's total isn't returned.
         'lift', case when p_keyword is not null and dreams >= 5 and place_total >= 30 then
           (select round(((dreams + 20 * o.share) / (place_total + 20)) / nullif(o.share, 0), 1) from overall o)
         end
       ) order by dreams desc, country, name) from places),
      '[]'::jsonb)
  );
$$;

create or replace function public.atlas_nights(p_from date, p_to date, p_keyword text default null)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('night', n.night, 'dreams', n.dreams) order by n.night), '[]'::jsonb)
  from (
    select d.dream_date as night, count(*) as dreams
    from (select * from public.dreams where on_atlas) d
    where p_from is not null and p_to is not null and p_to - p_from between 0 and 400
      and d.dream_date between p_from and p_to
      and (p_keyword is null or p_keyword = any (d.keywords))
    group by d.dream_date
    having p_keyword is null or count(distinct d.user_id) >= 3
  ) n;
$$;

create or replace function public.atlas_summary(p_from date, p_to date, p_keyword text default null)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with hit as (
    select d.user_id, d.emotion, d.category, d.clarity
    from (select * from public.dreams where on_atlas) d
    where d.dream_date <= coalesce(p_to, current_date)
      and (p_from is null or d.dream_date >= p_from)
      and (p_keyword is null or p_keyword = any (d.keywords))
  ),
  size as (
    select count(*) as dreams, count(distinct user_id) as people from hit
  )
  select case when s.dreams >= 30 and s.people >= 5 then jsonb_build_object(
    'dreams', s.dreams,
    'emotions', (select coalesce(jsonb_object_agg(x.emotion, x.n), '{}'::jsonb)
                 from (select h.emotion, count(*) as n from hit h group by h.emotion) x),
    'categories', (select coalesce(jsonb_object_agg(x.category, x.n), '{}'::jsonb)
                   from (select h.category, count(*) as n from hit h group by h.category) x),
    'clarity', (select coalesce(jsonb_object_agg(x.clarity, x.n), '{}'::jsonb)
                from (select h.clarity, count(*) as n from hit h group by h.clarity) x)
  ) end
  from size s;
$$;

create or replace function public.profile_comparison(p_days int, p_country text, p_city_id int, p_keywords text[])
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with others as (
    select d.user_id, d.emotion, d.category, d.keywords, d.city_id, c.country
    from (select * from public.dreams where on_atlas) d
    left join public.cities c on c.id = d.city_id
    where auth.uid() is not null
      and (p_days is null or p_days in (90, 365))
      and d.user_id <> auth.uid()
      and d.dream_date <= current_date
      and (p_days is null or d.dream_date > current_date - p_days)
  ),
  scoped as (
    select 'everyone' as scope, o.* from others o
    union all
    select 'region', o.* from others o where o.country = p_country
    union all
    select 'city', o.* from others o where o.country = p_country and o.city_id = p_city_id
  ),
  sizes as (
    select s.scope, count(*) as dreams, count(distinct s.user_id) as people
    from scoped s
    group by s.scope
  ),
  -- People left over when the smaller group is taken out of the bigger one.
  leftover as (
    select
      (select count(distinct o.user_id) from others o where o.country is distinct from p_country) as outside_region,
      (select count(distinct o.user_id) from others o
        where o.country = p_country and o.city_id is distinct from p_city_id) as outside_city
  ),
  flags as (
    select
      coalesce(e.dreams >= 30 and e.people >= 5, false) as everyone_ok,
      coalesce(r.dreams >= 30 and r.people >= 5, false)
        and (l.outside_region = 0 or l.outside_region >= 5) as region_ok,
      coalesce(c.dreams >= 30 and c.people >= 5, false)
        and (l.outside_city = 0 or l.outside_city >= 5) as city_ok
    from leftover l
    left join sizes e on e.scope = 'everyone'
    left join sizes r on r.scope = 'region'
    left join sizes c on c.scope = 'city'
  ),
  shown as (
    select 'everyone' as scope from flags where everyone_ok
    union all
    select 'region' from flags where everyone_ok and region_ok
    union all
    select 'city' from flags where everyone_ok and region_ok and city_ok
  )
  select jsonb_build_object(
    'others_dreams', coalesce((select z.dreams from sizes z where z.scope = 'everyone'), 0),
    'groups', coalesce((
      select jsonb_object_agg(sh.scope, jsonb_build_object(
        'dreams', (select z.dreams from sizes z where z.scope = sh.scope),
        'emotions', (
          select coalesce(jsonb_object_agg(x.emotion, x.n), '{}'::jsonb)
          from (select s.emotion, count(*) as n from scoped s where s.scope = sh.scope group by s.emotion) x),
        'categories', (
          select coalesce(jsonb_object_agg(x.category, x.n), '{}'::jsonb)
          from (select s.category, count(*) as n from scoped s where s.scope = sh.scope group by s.category) x),
        'keywords', (
          select coalesce(jsonb_object_agg(x.k, x.n), '{}'::jsonb)
          from (
            select u.k, count(*) as n
            from scoped s
            cross join lateral (select distinct k from unnest(s.keywords) as k) u
            where s.scope = sh.scope and u.k = any (coalesce(p_keywords[1:20], '{}'))
            group by u.k
          ) x)
      ))
      from shown sh
    ), '{}'::jsonb)
  );
$$;

create or replace function public.research_counts(p_dataset text)
returns table (key text[], dreams bigint)
language sql
stable
security definer
set search_path = ''
as $$
  with base as (
    select d.user_id, to_char(d.dream_date, 'YYYY-MM') as month, coalesce(c.country, 'unknown') as country,
           d.emotion, d.category, d.keywords
    from (select * from public.dreams where on_atlas) d
    left join public.cities c on c.id = d.city_id
    where public.member_tier(auth.uid()) = 'patron'
  ),
  grouped as (
    select array[b.country, b.month] as k, b.user_id from base b where p_dataset = 'dreams-by-country'
    union all
    select array[u.kw, b.country, b.month], b.user_id
    from base b
    cross join lateral (select distinct kw from unnest(b.keywords) as kw) u
    where p_dataset = 'keywords-by-country'
    union all
    select array[b.emotion, b.country, b.month], b.user_id from base b where p_dataset = 'emotions-by-country'
    union all
    select array[b.category, b.month], b.user_id from base b where p_dataset = 'categories-by-month'
  )
  select g.k, count(*)
  from grouped g
  group by g.k
  having count(*) >= 10 and count(distinct g.user_id) >= 3;
$$;

