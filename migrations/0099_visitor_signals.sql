-- 0099: the one-tap check-in for visitors without an account ("how did last night's dream feel?").
-- Kept: the night, a feeling from a fixed list, a country code, and a keyed code standing in for the
-- connection (24 characters from the address + 8 from the browser type; the key changes every month,
-- so months can't be joined up, and codes over 45 days old are erased). No text, no address.
-- Never mixed into the dream counts. Written only by the server.
create table if not exists visitor_signals (
  id bigint generated always as identity primary key,
  night date not null,
  country text not null check (country ~ '^[A-Z]{2}$'),
  feeling text not null check (feeling in ('peaceful', 'happy', 'curious', 'anxious', 'fearful', 'sad', 'none')),
  who text check (who ~ '^[0-9a-f]+$' and length(who) = 32),
  created_at timestamptz not null default now(),
  unique (who, night)
);
create index if not exists visitor_signals_night_idx on visitor_signals (night);
alter table visitor_signals enable row level security;
revoke all on visitor_signals from anon, authenticated;
grant select, insert, update, delete on visitor_signals to service_role;

-- Saves an answer, or changes tonight's. At most 5 browsers per connection a night, and a site cap.
create or replace function add_visitor_signal(p_who text, p_night date, p_country text, p_feeling text, p_site_limit int)
returns text language plpgsql security definer set search_path = public as $$
begin
  if p_night < current_date - 1 or p_night > current_date + 1 then return 'refused'; end if;
  update visitor_signals set who = null where who is not null and night < current_date - 45;
  update visitor_signals set country = p_country, feeling = p_feeling where who = p_who and night = p_night;
  if found then return 'changed'; end if;
  if (select count(*) from visitor_signals where night = p_night and left(who, 24) = left(p_who, 24)) >= 5
    or (select count(*) from visitor_signals where night = p_night) >= p_site_limit then return 'full'; end if;
  insert into visitor_signals (who, night, country, feeling) values (p_who, p_night, p_country, p_feeling)
    on conflict (who, night) do update set country = excluded.country, feeling = excluded.feeling;
  return 'saved';
end $$;
revoke all on function add_visitor_signal(text, date, text, text, int) from public, anon, authenticated;
grant execute on function add_visitor_signal(text, date, text, text, int) to service_role;

-- What anyone may see, for the last 30 nights. "People" are different connections within one month
-- (the codes change monthly, so counting across months would count one person twice).
--   a country: 3+ people. Its most common feeling: 10+ answers from 5+ people.
--   the world's split of feelings: 10+ answers from 5+ people.
create or replace function visitor_signals_public()
returns jsonb language sql stable security definer set search_path = public as $$
  with recent as (
    select * from visitor_signals where night > current_date - 30 and night <= current_date + 1 and who is not null
  ), months as (
    select country, count(distinct left(who, 24)) as people from recent group by country, date_trunc('month', night)
  ), places as (
    select r.country, count(*) as n, (select max(people) from months m where m.country = r.country) as people,
      mode() within group (order by feeling) filter (where feeling <> 'none') as top
    from recent r group by r.country
  ), world as (
    select count(*) as n, coalesce((select max(p) from (select count(distinct left(who, 24)) as p from recent group by date_trunc('month', night)) x), 0) as people from recent
  )
  select jsonb_build_object(
    'places', coalesce((select jsonb_agg(jsonb_build_object('country', country, 'answers', n,
      'top', case when n >= 10 and people >= 5 then top end) order by n desc, country) from places where people >= 3), '[]'::jsonb),
    'answers', (select case when people >= 3 then n else 0 end from world),
    'feelings', case when (select n >= 10 and people >= 5 from world)
      then (select jsonb_object_agg(feeling, n) from (select feeling, count(*) as n from recent group by feeling) f) end
  );
$$;
revoke all on function visitor_signals_public() from public;
grant execute on function visitor_signals_public() to anon, authenticated, service_role;
