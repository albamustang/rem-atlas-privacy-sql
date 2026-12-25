-- 0088: keep the data honest (his decision, 13 Dec 2026).
-- (1) Daily cap: a person can start at most 2 nights a day (members 5), counting dreams and
--     "no dream recalled" nights together. A night counts once, whichever table it lands in first,
--     so a dawn fragment finished later, or night answers saved beside a dream, never count twice.
--     Edits never count, and deleting does not give an allowance back (we count created_at, and a
--     deleted row's night simply stops existing; see the ledger below).
--     "Today" is the person's own day (reminder time zone, else UTC).
-- (2) Old backfill stays off the atlas: a dream logged more than 30 days after its date saves to
--     the journal with on_atlas = false and cannot be switched on. Atlas functions already read
--     only on_atlas dreams (0085), so no function changes.
-- Not a membership perk: it is a data-quality guard. Message comes from saveError (RA429).

-- A small ledger of nights started per person per local day, so deletes can't refund the cap.
create table if not exists public.night_starts (
  user_id uuid not null references auth.users(id) on delete cascade,
  night date not null,
  local_day date not null,
  primary key (user_id, night)
);
alter table public.night_starts enable row level security; -- no policies: definer functions only
create index if not exists night_starts_day on public.night_starts (user_id, local_day);

create or replace function public.log_day_today(p_user uuid)
returns date
language sql
stable
security definer
set search_path = ''
as $$
  select (now() at time zone coalesce(
    (select p.reminder_tz from public.profiles p where p.user_id = p_user and p.reminder_tz is not null), 'UTC'))::date;
$$;

-- One check for every way a night can start. Raises RA429 when the day is used up.
create or replace function public.night_cap_check(p_user uuid, p_night date)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_day date; v_used int; v_cap int;
begin
  -- Server jobs (no signed-in user) are not limited.
  if auth.uid() is null then return; end if;
  -- A night already started (on any day, by either table) never counts again.
  if exists (select 1 from public.night_starts s where s.user_id = p_user and s.night = p_night)
     or exists (select 1 from public.dreams d where d.user_id = p_user and d.dream_date = p_night)
     or exists (select 1 from public.sleep_nights n where n.user_id = p_user and n.night = p_night) then
    return;
  end if;
  v_day := public.log_day_today(p_user);
  select count(*) into v_used from public.night_starts s where s.user_id = p_user and s.local_day = v_day;
  v_cap := case when public.member_tier(p_user) is not null then 5 else 2 end;
  if v_used >= v_cap then
    raise exception 'daily night limit reached (%)', v_cap using errcode = 'RA429';
  end if;
  insert into public.night_starts (user_id, night, local_day) values (p_user, p_night, v_day) on conflict do nothing;
end;
$$;

create or replace function public.dreams_night_cap()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' or new.dream_date is distinct from old.dream_date then
    perform public.night_cap_check(new.user_id, new.dream_date);
  end if;
  return new;
end;
$$;
create or replace function public.sleep_nights_night_cap()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.night_cap_check(new.user_id, new.night);
  return new;
end;
$$;

drop trigger if exists dreams_daily_cap on public.dreams;
create trigger dreams_daily_cap before insert or update of dream_date on public.dreams
  for each row execute function public.dreams_night_cap();
drop trigger if exists sleep_nights_daily_cap on public.sleep_nights;
create trigger sleep_nights_daily_cap before insert on public.sleep_nights
  for each row execute function public.sleep_nights_night_cap();

-- Old backfill: logged more than 30 days after the dream's date = journal only.
create or replace function public.dreams_backfill_off_atlas()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.dream_date < (coalesce(new.created_at, now()) at time zone 'UTC')::date - 30 then
    new.on_atlas := false;
  end if;
  return new;
end;
$$;
drop trigger if exists dreams_backfill_off_atlas on public.dreams;
create trigger dreams_backfill_off_atlas before insert or update of dream_date, on_atlas on public.dreams
  for each row execute function public.dreams_backfill_off_atlas();

-- Existing old backfill goes off the atlas once, now.
update public.dreams set on_atlas = false
where on_atlas and dream_date < (created_at at time zone 'UTC')::date - 30;

revoke all on function public.night_cap_check(uuid, date), public.dreams_night_cap(),
  public.sleep_nights_night_cap(), public.log_day_today(uuid), public.dreams_backfill_off_atlas()
  from public, anon, authenticated;
