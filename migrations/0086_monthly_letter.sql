-- 0086: "your month in dreams", a monthly email for members (sweep item 14, 1 Dec 2026).
-- Uses the same switch as the weekly letter (profiles.weekly_letter) and the same stop link.
-- The email is built by the server from the person's own logs; it never contains dream text.

alter table public.profiles
  add column if not exists month_last_sent date;

-- Members whose local date is the 1st to the 3rd of a month, 09:00 or later, who haven't had this
-- month's email and logged at least one night in the month just ended. Marks them sent in the same
-- statement, so overlapping runs can't send twice. Returns the month it covers (its first day).
create or replace function public.claim_due_month_letters(max_rows int default 40)
returns table (user_id uuid, email text, tz text, month date)
language sql
security definer
set search_path = ''
as $$
  with due as (
    select p.user_id, u.email, p.reminder_tz as tz,
           (now() at time zone p.reminder_tz)::date as local_today,
           (date_trunc('month', now() at time zone p.reminder_tz) - interval '1 month')::date as month_start,
           date_trunc('month', now() at time zone p.reminder_tz)::date as this_month
    from public.profiles p
    join auth.users u on u.id = p.user_id
    where p.weekly_letter
      and u.email is not null
      and u.email_confirmed_at is not null
      and public.member_tier(p.user_id) is not null
      and extract(day from now() at time zone p.reminder_tz) <= 3
      and extract(hour from now() at time zone p.reminder_tz) >= 9
      and (p.month_last_sent is null or p.month_last_sent < date_trunc('month', now() at time zone p.reminder_tz)::date)
    limit max_rows * 4
    for update of p skip locked
  ),
  active as (
    select due.* from due
    where exists (select 1 from public.dreams d where d.user_id = due.user_id and d.dream_date >= due.month_start and d.dream_date < due.this_month)
       or exists (select 1 from public.sleep_nights s where s.user_id = due.user_id and s.night >= due.month_start and s.night < due.this_month)
    limit max_rows
  )
  update public.profiles p
  set month_last_sent = active.local_today
  from active
  where p.user_id = active.user_id
  returning p.user_id, active.email, active.tz, active.month_start;
$$;
revoke all on function public.claim_due_month_letters(int) from public, anon, authenticated;
grant execute on function public.claim_due_month_letters(int) to service_role;
