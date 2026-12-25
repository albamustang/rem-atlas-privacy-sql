-- 0080: REM Labs build-out (his ask 2026-11-24: "do 1-4").
--
-- (1) Bedtime reminders for joined experiments. Opt-in, per person: an hour between 17:00 and 23:00 in
--     their own time zone (profiles.reminder_tz, already used by the morning reminder). Due when it's
--     that hour, they haven't been reminded today, and at least one experiment they've joined is open
--     and has no card drawn yet for tonight. Tonight = the morning date they'll log under, which in
--     the evening is tomorrow's local date. Marked as reminded in the same statement, so overlapping
--     cron runs can't send twice. Tomorrow's picture is a morning experiment, so it isn't included.
-- (2) "I'd join this" on proposed experiments: one row per person per idea, own rows only; the public
--     sees counts per idea, never who.

alter table public.profiles
  add column if not exists lab_reminder boolean not null default false,
  add column if not exists lab_reminder_hour smallint not null default 21 check (lab_reminder_hour between 17 and 23),
  add column if not exists lab_reminded_on date;

create or replace function public.set_lab_reminder(p_on boolean, p_hour int)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'log in first' using errcode = '42501'; end if;
  if p_hour is null or p_hour < 17 or p_hour > 23 then raise exception 'pick an evening hour' using errcode = 'P0001'; end if;
  update public.profiles set lab_reminder = coalesce(p_on, false), lab_reminder_hour = p_hour where user_id = auth.uid();
end $$;
revoke all on function public.set_lab_reminder(boolean, int) from public, anon;
grant execute on function public.set_lab_reminder(boolean, int) to authenticated;

create or replace function public.claim_due_lab_reminders(max_rows int default 90)
returns table (user_id uuid, email text, experiments text[])
language sql security definer set search_path = '' as $$
  with base as (
    select p.user_id, (now() at time zone p.reminder_tz)::date as local_today
    from public.profiles p
    where p.lab_reminder
      and extract(hour from now() at time zone p.reminder_tz) = p.lab_reminder_hour
      and (p.lab_reminded_on is null or p.lab_reminded_on < (now() at time zone p.reminder_tz)::date)
      and not exists (select 1 from public.suspended_users s where s.user_id = p.user_id)
  ), wanted as (
    select b.user_id, b.local_today,
      array_remove(array[
        case when coalesce((select value from public.site_settings where key = 'recall_test_live'), false)
              and exists (select 1 from public.recall_consent c where c.user_id = b.user_id)
              and not exists (select 1 from public.recall_trials t where t.user_id = b.user_id and t.night = b.local_today + 1)
             then 'recall' end,
        case when coalesce((select value from public.site_settings where key = 'list_test_live'), false)
              and exists (select 1 from public.list_consent c where c.user_id = b.user_id)
              and not exists (select 1 from public.list_trials t where t.user_id = b.user_id and t.night = b.local_today + 1)
             then 'list' end
      ], null) as experiments
    from base b
  ), due as (
    select w.* from wanted w where cardinality(w.experiments) > 0 limit max_rows
  ), marked as (
    update public.profiles p set lab_reminded_on = due.local_today
    from due where p.user_id = due.user_id
    returning p.user_id
  )
  select m.user_id, case when u.email_confirmed_at is not null then u.email::text end, d.experiments
  from marked m join due d on d.user_id = m.user_id join auth.users u on u.id = m.user_id;
$$;
revoke all on function public.claim_due_lab_reminders(int) from public, anon, authenticated;
grant execute on function public.claim_due_lab_reminders(int) to service_role;

create table if not exists public.lab_interest (
  user_id uuid not null references auth.users(id) on delete cascade,
  proposal text not null check (proposal ~ '^[a-z0-9-]{2,40}$'),
  created_at timestamptz not null default now(),
  primary key (user_id, proposal)
);
alter table public.lab_interest enable row level security;
create policy "owner reads own lab interest" on public.lab_interest for select using (auth.uid() = user_id);
create policy "owner adds own lab interest" on public.lab_interest for insert with check (auth.uid() = user_id);
create policy "owner removes own lab interest" on public.lab_interest for delete using (auth.uid() = user_id);
grant select, insert, delete on public.lab_interest to authenticated;
revoke all on public.lab_interest from anon;

create or replace function public.lab_interest_counts()
returns table (proposal text, people int)
language sql stable security definer set search_path = '' as $$
  select proposal, count(*)::int from public.lab_interest group by proposal;
$$;
grant execute on function public.lab_interest_counts() to anon, authenticated;
