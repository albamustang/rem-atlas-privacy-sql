-- 0092: "The same mall?", a REM Labs experiment (his ask 17 Dec 2026). People who've dreamed of a
-- mall pick what was in it from 16 parts in random order: 8 that Mall World stories describe and 8
-- matched decoys nobody describes. Then: had they heard of Mall World before the first such dream?
-- If stories plant the dream, people who'd heard first should pick more story parts than decoys.
-- Anyone 18+ can answer without an account (no name, address or id kept). Logged in: one answer, the
-- first, gone with the account or whenever they remove it. Written only by the server. The public
-- sees how many have answered, never which way it's going, until the study stops.
-- Locked by site_settings.mall_test_live until it's registered on OSF (admins can pilot).
insert into public.site_settings values ('mall_test_live', false) on conflict (key) do nothing;

create table if not exists public.mall_test_answers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users(id) on delete cascade,
  dreamed boolean not null,
  items text[] not null default '{}' check (cardinality(items) <= 16),
  heard text not null check (heard in ('today', 'after', 'before', 'unsure')),
  via text not null default '' check (via ~ '^[a-z0-9-]{0,20}$'),
  secs int not null check (secs between 0 and 3600),
  created_at timestamptz not null default now(),
  check (dreamed or cardinality(items) = 0)
);
alter table public.mall_test_answers enable row level security;
revoke all on public.mall_test_answers from anon, authenticated;
grant select, delete on public.mall_test_answers to authenticated;
grant select, insert, delete on public.mall_test_answers to service_role;
drop policy if exists "own mall test answer" on public.mall_test_answers;
create policy "own mall test answer" on public.mall_test_answers for select using (auth.uid() = user_id);
drop policy if exists "delete own mall test answer" on public.mall_test_answers;
create policy "delete own mall test answer" on public.mall_test_answers for delete using (auth.uid() = user_id);

create or replace function public.mall_test_open()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select value from public.site_settings where key = 'mall_test_live'), false) or public.is_site_admin();
$$;
revoke all on function public.mall_test_open() from public;
grant execute on function public.mall_test_open() to anon, authenticated;

-- Progress only. "counted" = usable answers in the two groups being compared, at most 400 from each
-- (the registered stopping rule). How many have had the dream shows from 30 answers up.
create or replace function public.mall_test_results()
returns jsonb language sql stable security definer set search_path = '' as $$
  with a as (select * from public.mall_test_answers),
  u as (select heard from a where dreamed and secs >= 10 and cardinality(items) < 16 and not (heard = 'today' and via = 'read')),
  n as (select (select count(*)::int from a) as total, (select count(*)::int from a where dreamed) as dreamed,
               (select least(400, count(*))::int from u where heard = 'before') + (select least(400, count(*))::int from u where heard = 'today') as counted)
  select jsonb_build_object('total', total, 'counted', counted) || case when total >= 30 then jsonb_build_object('dreamed', dreamed) else '{}'::jsonb end from n;
$$;
revoke all on function public.mall_test_results() from public;
grant execute on function public.mall_test_results() to anon, authenticated, service_role;
