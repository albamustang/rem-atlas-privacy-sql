-- REM Atlas: morning check-in and dream incubation (tools plan, batch 5). Run once in the
-- Supabase SQL editor. Safe to run twice.
--
-- morning_checks: two taps on waking (how rested, the mood you woke in), one row per night.
-- dream_incubations: a theme you asked to dream about at bedtime, and your own answer the next
-- morning to "did it show up?".
-- Both are about your sleep and state of mind, so owner only: never public, never on the map,
-- never counted in any shared statistic, never sent to AI.

create table if not exists morning_checks (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  night date not null,
  rested smallint check (rested between 1 and 5),
  mood text check (mood in ('pleasant', 'neutral', 'unpleasant')),
  created_at timestamptz not null default now(),
  primary key (user_id, night),
  constraint morning_checks_something check (rested is not null or mood is not null)
);

create table if not exists dream_incubations (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  night date not null,
  theme text not null check (char_length(theme) between 1 and 80),
  showed_up text check (showed_up in ('yes', 'partly', 'no')),
  created_at timestamptz not null default now(),
  answered_at timestamptz,
  primary key (user_id, night)
);

-- Times are the database's, and an answer can't arrive before the morning it is about.
create or replace function morning_rows_guard() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
  else
    new.created_at := old.created_at;
    new.user_id := old.user_id;
    new.night := old.night;
  end if;
  if tg_table_name = 'dream_incubations' then
    if new.showed_up is null then
      new.answered_at := null;
    elsif tg_op = 'INSERT' or old.showed_up is distinct from new.showed_up then
      if new.night > current_date + 1 then
        raise exception 'That night has not happened yet.';
      end if;
      new.answered_at := now();
    else
      new.answered_at := old.answered_at;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists morning_checks_guard on morning_checks;
create trigger morning_checks_guard before insert or update on morning_checks
  for each row execute function morning_rows_guard();
drop trigger if exists dream_incubations_guard on dream_incubations;
create trigger dream_incubations_guard before insert or update on dream_incubations
  for each row execute function morning_rows_guard();

alter table morning_checks enable row level security;
drop policy if exists "owner reads own morning checks" on morning_checks;
drop policy if exists "owner writes own morning checks" on morning_checks;
drop policy if exists "owner edits own morning checks" on morning_checks;
drop policy if exists "owner deletes own morning checks" on morning_checks;
create policy "owner reads own morning checks" on morning_checks for select using (auth.uid() = user_id);
-- Only for this morning (a day either side covers every time zone): no filling in the past.
create policy "owner writes own morning checks" on morning_checks for insert
  with check (auth.uid() = user_id and night between current_date - 1 and current_date + 1);
create policy "owner edits own morning checks" on morning_checks for update
  using (auth.uid() = user_id and night between current_date - 1 and current_date + 1)
  with check (auth.uid() = user_id);
create policy "owner deletes own morning checks" on morning_checks for delete using (auth.uid() = user_id);
grant select, insert, update, delete on morning_checks to authenticated;

alter table dream_incubations enable row level security;
drop policy if exists "owner reads own incubations" on dream_incubations;
drop policy if exists "owner writes own incubations" on dream_incubations;
drop policy if exists "owner edits own incubations" on dream_incubations;
drop policy if exists "owner deletes own incubations" on dream_incubations;
create policy "owner reads own incubations" on dream_incubations for select using (auth.uid() = user_id);
-- A theme is set the evening before (or in the small hours of) the night it is for.
create policy "owner writes own incubations" on dream_incubations for insert
  with check (auth.uid() = user_id and night between current_date - 1 and current_date + 1);
-- Changing the theme or answering stays open for a few days, then the row is settled.
create policy "owner edits own incubations" on dream_incubations for update
  using (auth.uid() = user_id and night >= current_date - 3)
  with check (auth.uid() = user_id);
create policy "owner deletes own incubations" on dream_incubations for delete using (auth.uid() = user_id);
grant select, insert, update, delete on dream_incubations to authenticated;
