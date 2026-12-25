-- 0093: the Sunday letter for everyone (retention item 5). Members get the full letter; free
-- accounts get a short one (their week, new themes, one Academy lesson). Same switch
-- (profiles.weekly_letter, on by default), same signed stop link, same "logged in the last 28
-- days" rule, so nobody who has stopped using the site is emailed. The return type gains
-- `member`, so the function is dropped and made again. Safe to run twice.

drop function if exists public.claim_due_letters(int);

create function public.claim_due_letters(max_rows int default 90)
returns table (user_id uuid, email text, tz text, member boolean)
language sql
security definer
set search_path = ''
as $$
  with due as (
    select p.user_id, u.email, p.reminder_tz as tz,
           (now() at time zone p.reminder_tz)::date as local_today,
           public.member_tier(p.user_id) is not null as member
    from public.profiles p
    join auth.users u on u.id = p.user_id
    where p.weekly_letter
      and u.email is not null
      and u.email_confirmed_at is not null
      and extract(dow from now() at time zone p.reminder_tz) = 0
      and extract(hour from now() at time zone p.reminder_tz) >= 9
      and (p.letter_last_sent is null or p.letter_last_sent <= (now() at time zone p.reminder_tz)::date - 6)
      and (
        exists (select 1 from public.dreams d where d.user_id = p.user_id and d.created_at > now() - interval '28 days')
        or exists (select 1 from public.sleep_nights s where s.user_id = p.user_id and s.created_at > now() - interval '28 days')
      )
    limit max_rows
    for update of p skip locked
  )
  update public.profiles p
  set letter_last_sent = due.local_today
  from due
  where p.user_id = due.user_id
  returning p.user_id, due.email, due.tz, due.member;
$$;
revoke all on function public.claim_due_letters(int) from public, anon, authenticated;
grant execute on function public.claim_due_letters(int) to service_role;
