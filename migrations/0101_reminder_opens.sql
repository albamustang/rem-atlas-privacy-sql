-- REM Atlas: the morning reminder can open the two-tap check-in instead of the dream log. Run once
-- in the Supabase SQL editor. Safe to run twice; no data is removed.
--
-- One reminder a day still: this only chooses what it asks for. Everyone stays on 'log' until they
-- choose otherwise. On 'check', a check-in already made that morning also means no reminder.

alter table public.profiles add column if not exists reminder_opens text not null default 'log';
alter table public.profiles drop constraint if exists profiles_reminder_opens_check;
alter table public.profiles add constraint profiles_reminder_opens_check check (reminder_opens in ('log', 'check'));

-- Same as in 0036, plus what the reminder opens. Dropped first because the columns it returns change.
drop function if exists public.claim_due_checkins(int);
create function public.claim_due_checkins(max_rows int default 90)
returns table (user_id uuid, email text, opens text)
language sql
security definer
set search_path = ''
as $$
  with due as (
    select p.user_id,
           case when p.reminder_enabled then u.email end as email,
           p.reminder_opens as opens,
           (now() at time zone p.reminder_tz)::date as local_today
    from public.profiles p
    join auth.users u on u.id = p.user_id
    where u.email_confirmed_at is not null
      and (
        (p.reminder_enabled and u.email is not null)
        or exists (select 1 from public.push_subscriptions s where s.user_id = p.user_id)
      )
      and extract(hour from now() at time zone p.reminder_tz) = p.reminder_hour
      and (p.reminder_last_sent is null or p.reminder_last_sent < (now() at time zone p.reminder_tz)::date)
      and not exists (
        select 1 from public.dreams d
        where d.user_id = p.user_id
          and d.created_at >= ((now() at time zone p.reminder_tz)::date)::timestamp at time zone p.reminder_tz
      )
      and not exists (
        select 1 from public.sleep_nights s
        where s.user_id = p.user_id
          and s.created_at >= ((now() at time zone p.reminder_tz)::date)::timestamp at time zone p.reminder_tz
      )
      and not (p.reminder_opens = 'check' and exists (
        select 1 from public.morning_checks m
        where m.user_id = p.user_id and m.night = (now() at time zone p.reminder_tz)::date
      ))
    limit max_rows
    for update of p skip locked
  )
  update public.profiles p
  set reminder_last_sent = due.local_today
  from due
  where p.user_id = due.user_id
  returning p.user_id, due.email, due.opens;
$$;
revoke all on function public.claim_due_checkins(int) from public, anon, authenticated;
grant execute on function public.claim_due_checkins(int) to service_role;
