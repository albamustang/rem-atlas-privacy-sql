-- REM Atlas: the daily update email (17 Dec 2026). Two things, both for our server only:
--   site_tally      how many times each kind of page was opened and each link pressed, per day.
--                   Plain totals: no person, no address, no device, no cookie.
--   daily_update()  yesterday's numbers for the email: counts only, never a name, email or text.
-- Days are UK days.

create table if not exists public.site_tally (
  day date not null,
  kind text not null check (kind in ('view', 'click', 'from')),
  key text not null check (length(key) between 1 and 80),
  n int not null default 1,
  primary key (day, kind, key)
);
alter table public.site_tally enable row level security;
revoke all on public.site_tally from public, anon, authenticated;

-- Add one. At most 400 different keys a day, so nobody can fill the table with made-up ones.
create or replace function public.bump_tally(p_kind text, p_key text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  today date := (now() at time zone 'Europe/London')::date;
begin
  update public.site_tally set n = n + 1 where day = today and kind = p_kind and key = p_key;
  if found then return; end if;
  if (select count(*) from public.site_tally where day = today) >= 400 then return; end if;
  insert into public.site_tally (day, kind, key) values (today, p_kind, p_key)
  on conflict (day, kind, key) do update set n = public.site_tally.n + 1;
end;
$$;
revoke all on function public.bump_tally(text, text) from public, anon, authenticated;
grant execute on function public.bump_tally(text, text) to service_role;

create or replace function public.daily_update(p_day date)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with d as (
    select (p_day::timestamp at time zone 'Europe/London') as a,
           ((p_day + 1)::timestamp at time zone 'Europe/London') as b
  )
  select jsonb_build_object(
    'signups', (select count(*) from auth.users, d where created_at >= a and created_at < b),
    'confirmed', (select count(*) from auth.users, d where created_at >= a and created_at < b and email_confirmed_at is not null),
    'accounts', (select count(*) from auth.users),
    'dreams', (select count(*) from public.dreams, d where created_at >= a and created_at < b),
    'dreamers', (select count(distinct user_id) from public.dreams, d where created_at >= a and created_at < b),
    'all_dreams', (select count(*) from public.dreams),
    'nights', (select count(*) from public.sleep_nights, d where created_at >= a and created_at < b and no_recall),
    'members', (select count(*) from public.memberships where status in ('active', 'trialing', 'past_due')
                  and (stripe_subscription_id is not null or play_purchase_token is not null)),
    'views', (select coalesce(sum(n), 0) from public.site_tally where day = p_day and kind = 'view'),
    'clicks', (select coalesce(sum(n), 0) from public.site_tally where day = p_day and kind = 'click'),
    'week_views', (select coalesce(sum(n), 0) from public.site_tally where kind = 'view' and day > p_day - 7 and day <= p_day),
    'pages', (select coalesce(jsonb_agg(jsonb_build_array(key, n) order by n desc, key), '[]') from
                (select key, n from public.site_tally where day = p_day and kind = 'view' order by n desc, key limit 8) t),
    'links', (select coalesce(jsonb_agg(jsonb_build_array(key, n) order by n desc, key), '[]') from
                (select key, n from public.site_tally where day = p_day and kind = 'click' order by n desc, key limit 8) t),
    'sources', (select coalesce(jsonb_agg(jsonb_build_array(key, n) order by n desc, key), '[]') from
                (select key, n from public.site_tally where day = p_day and kind = 'from' order by n desc, key limit 6) t)
  );
$$;
revoke all on function public.daily_update(date) from public, anon, authenticated;
grant execute on function public.daily_update(date) to service_role;
