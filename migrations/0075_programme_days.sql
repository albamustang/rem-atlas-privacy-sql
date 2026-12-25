-- REM Atlas: recall coach and lucid programme (tools plan, batch 7). Run once in the Supabase
-- SQL editor. Safe to run twice.
--
-- programme_days: which steps of a guided programme you have ticked, and on which day.
--   recall: 14 steps, free. lucid: 7 steps, members only to tick (anyone keeps what they did).
-- Steps go in order, one a day at most, so a programme can't be rushed through in one sitting.
-- Starting again means deleting your rows. Owner only: never public, never sent to AI.

create table if not exists programme_days (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  programme text not null check (programme in ('recall', 'lucid')),
  day smallint not null check (day between 1 and 14),
  done_on date not null default current_date,
  created_at timestamptz not null default now(),
  primary key (user_id, programme, day),
  unique (user_id, programme, done_on)
);

create or replace function programme_days_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  last_day int;
begin
  new.created_at := now();
  if new.done_on is null or new.done_on not between current_date - 1 and current_date + 1 then
    raise exception 'A step can only be ticked for today.';
  end if;
  if new.programme = 'lucid' then
    if new.day > 7 then
      raise exception 'That programme has 7 steps.';
    end if;
    if public.member_tier(new.user_id) is null then
      raise exception 'The lucid programme is for members.' using hint = 'members';
    end if;
  end if;
  select coalesce(max(day), 0) into last_day from programme_days where user_id = new.user_id and programme = new.programme;
  if new.day <> last_day + 1 then
    raise exception 'Steps go in order.';
  end if;
  return new;
end $$;

drop trigger if exists programme_days_guard on programme_days;
create trigger programme_days_guard before insert on programme_days
  for each row execute function programme_days_guard();

alter table programme_days enable row level security;
drop policy if exists "owner reads own programme days" on programme_days;
drop policy if exists "owner ticks own programme days" on programme_days;
drop policy if exists "owner clears own programme days" on programme_days;
create policy "owner reads own programme days" on programme_days for select using (auth.uid() = user_id);
create policy "owner ticks own programme days" on programme_days for insert with check (auth.uid() = user_id);
create policy "owner clears own programme days" on programme_days for delete using (auth.uid() = user_id);
grant select, insert, delete on programme_days to authenticated;
revoke execute on function programme_days_guard() from public, anon, authenticated;
