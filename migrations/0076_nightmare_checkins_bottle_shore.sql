-- REM Atlas: nightmare weekly check-ins, and more for message in a bottle (tools plan, batch 8).
-- Run once in the Supabase SQL editor. Safe to run twice.

-- 1. nightmare_checkins: once a week, how many nights had a nightmare and how much they bothered
--    you (your own rating, not a clinical scale). Always for the current week, set by the
--    database. Health-related, so owner only: never public, never on the map, never sent to AI.
create table if not exists nightmare_checkins (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  week date not null,
  nights smallint not null check (nights between 0 and 7),
  bother smallint check (bother between 1 and 5),
  created_at timestamptz not null default now(),
  primary key (user_id, week)
);

create or replace function nightmare_checkins_guard() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    new.week := date_trunc('week', current_date)::date; -- this week (from Monday), whatever was sent
    new.created_at := now();
  else
    new.user_id := old.user_id;
    new.week := old.week;
    new.created_at := old.created_at;
  end if;
  return new;
end $$;

drop trigger if exists nightmare_checkins_guard on nightmare_checkins;
create trigger nightmare_checkins_guard before insert or update on nightmare_checkins
  for each row execute function nightmare_checkins_guard();

alter table nightmare_checkins enable row level security;
drop policy if exists "owner reads own nightmare checkins" on nightmare_checkins;
drop policy if exists "owner writes own nightmare checkins" on nightmare_checkins;
drop policy if exists "owner edits own nightmare checkins" on nightmare_checkins;
drop policy if exists "owner deletes own nightmare checkins" on nightmare_checkins;
create policy "owner reads own nightmare checkins" on nightmare_checkins for select using (auth.uid() = user_id);
create policy "owner writes own nightmare checkins" on nightmare_checkins for insert with check (auth.uid() = user_id);
-- Only this week's answer can be changed; earlier weeks are settled.
create policy "owner edits own nightmare checkins" on nightmare_checkins for update
  using (auth.uid() = user_id and week = date_trunc('week', current_date)::date) with check (auth.uid() = user_id);
create policy "owner deletes own nightmare checkins" on nightmare_checkins for delete using (auth.uid() = user_id);
grant select, insert, update, delete on nightmare_checkins to authenticated;

-- 2. Every bottle that has reached me, newest first: the same rules as my_bottle() (migration
--    0046), without the limit of one. No sender details. A dream made private, explicit or held
--    since then stops showing.
create or replace function public.my_bottles()
returns table (bottle_id uuid, dream_id uuid, description text, night date, place text, landed_on date, reacted boolean)
language sql stable security definer set search_path = '' as $$
  select b.id, d.id, d.public_description, d.dream_date,
         case when (select count(distinct o.user_id) from public.dreams o where o.city_id = d.city_id) >= 3 then c.name end,
         x.delivered_on, x.reacted_at is not null
  from public.bottle_deliveries x
  join public.bottles b on b.id = x.bottle_id
  join public.dreams d on d.id = b.dream_id
  left join public.cities c on c.id = d.city_id
  where x.recipient = auth.uid()
    and not d.is_private and not d.is_explicit
    and not exists (select 1 from public.moderation_holds h where h.dream_id = d.id)
  order by x.delivered_at desc
  limit 60;
$$;
revoke all on function public.my_bottles() from public, anon;
grant execute on function public.my_bottles() to authenticated;

-- 3. What a sender may know now also includes roughly how far the bottle travelled: the distance
--    between the city of the dream sent and the city of the recipient's latest dream, rounded to
--    the nearest 500 km. Never who, never which place. The distance is given only when 3+ people
--    have logged dreams in the recipient's city (the atlas floor); otherwise it stays unknown.
drop function if exists public.my_sent_bottles();
create function public.my_sent_bottles()
returns table (sent_on date, delivered boolean, reacted boolean, distance_km integer)
language sql stable security definer set search_path = '' as $$
  select b.sent_on, x.bottle_id is not null, x.reacted_at is not null,
         case when x.bottle_id is not null and sc.id is not null and rc.id is not null
                   and (select count(distinct o.user_id) from public.dreams o where o.city_id = rc.id) >= 3
              then (round(
                     6371 * 2 * asin(least(1, sqrt(
                       power(sin(radians(rc.lat - sc.lat) / 2), 2)
                       + cos(radians(sc.lat)) * cos(radians(rc.lat)) * power(sin(radians(rc.lon - sc.lon) / 2), 2)
                     ))) / 500
                   ) * 500)::integer
         end
  from public.bottles b
  join public.dreams sd on sd.id = b.dream_id
  left join public.cities sc on sc.id = sd.city_id
  left join public.bottle_deliveries x on x.bottle_id = b.id
  left join lateral (
    select mc.id, mc.lat, mc.lon from public.dreams md join public.cities mc on mc.id = md.city_id
    where md.user_id = x.recipient order by md.dream_date desc limit 1
  ) rc on true
  where b.user_id = auth.uid()
  order by b.sent_on desc
  limit 30;
$$;
revoke all on function public.my_sent_bottles() from public, anon;
grant execute on function public.my_sent_bottles() to authenticated;
