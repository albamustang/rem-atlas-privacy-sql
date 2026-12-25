-- 0096: one gentle "come back" email after 3 quiet days (his pick, 22 Dec 2026). Never a streak
-- warning: it goes once per quiet spell, only to people who logged at least 3 nights before going
-- quiet, only within 3 to 14 days of their last log, and only with the letters switch on
-- (profiles.weekly_letter, the same stop link). 09:00+ in their own time zone. Safe to run twice.

alter table public.profiles add column if not exists return_sent_at timestamptz;

create or replace function public.claim_due_return_letters(max_rows int default 40)
returns table (user_id uuid, email text, stars bigint)
language sql
security definer
set search_path = ''
as $$
  with last_log as (
    select x.user_id, max(x.created_at) as at, count(*) as n
    from (
      select d.user_id, d.created_at from public.dreams d
      union all
      select s.user_id, s.created_at from public.sleep_nights s
    ) x
    group by x.user_id
  ),
  due as (
    select p.user_id, u.email,
           (select count(*) from public.dreams d where d.user_id = p.user_id) as stars
    from public.profiles p
    join auth.users u on u.id = p.user_id
    join last_log l on l.user_id = p.user_id
    where p.weekly_letter
      and u.email is not null
      and u.email_confirmed_at is not null
      and l.n >= 3
      and l.at < now() - interval '3 days'
      and l.at > now() - interval '14 days'
      and (p.return_sent_at is null or p.return_sent_at < l.at)
      and extract(hour from now() at time zone p.reminder_tz) between 9 and 20
    limit max_rows
    for update of p skip locked
  )
  update public.profiles p
  set return_sent_at = now()
  from due
  where p.user_id = due.user_id
  returning p.user_id, due.email, due.stars;
$$;
revoke all on function public.claim_due_return_letters(int) from public, anon, authenticated;
grant execute on function public.claim_due_return_letters(int) to service_role;
