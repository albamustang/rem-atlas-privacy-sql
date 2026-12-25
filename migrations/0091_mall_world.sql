-- 0091: Mall World (his go-ahead 17 Dec 2026). Two things:
-- (1) The count on /mall-world: have you dreamed of it, which parts, and had you heard of it before
--     your first one. Anyone can answer without an account: those rows hold no name, address or id
--     that leads back to a person. Logged in, it's one answer each, changeable, and it goes with the
--     account. Written only by the server. The public sees totals, and only from 30 answers up.
-- (2) The exam key for the free course "mall-world" (order of src/content/academy-quizzes.ts).
create table if not exists public.mall_world_answers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users(id) on delete cascade,
  been boolean not null,
  places text[] not null default '{}' check (cardinality(places) <= 12),
  heard text not null check (heard in ('before', 'after', 'unsure', 'never')),
  created_at timestamptz not null default now()
);
alter table public.mall_world_answers enable row level security;
revoke all on public.mall_world_answers from anon, authenticated;
grant select, delete on public.mall_world_answers to authenticated;
grant select, insert, update, delete on public.mall_world_answers to service_role;
drop policy if exists "own mall answer" on public.mall_world_answers;
create policy "own mall answer" on public.mall_world_answers for select using (auth.uid() = user_id);
drop policy if exists "delete own mall answer" on public.mall_world_answers;
create policy "delete own mall answer" on public.mall_world_answers for delete using (auth.uid() = user_id);

-- Always the number of answers; the rest only once 30 people have answered, and the parts only once
-- 10 people say they've been.
create or replace function public.mall_world_results()
returns jsonb language sql stable security definer set search_path = '' as $$
  with a as (select * from public.mall_world_answers),
  n as (select count(*)::int as total, count(*) filter (where been)::int as been from a)
  select case when n.total < 30 then jsonb_build_object('total', n.total)
    else jsonb_build_object('total', n.total, 'been', n.been,
      'heard', case when n.been >= 10 then (select jsonb_object_agg(h.heard, h.c) from (select heard, count(*)::int as c from a where been group by heard) h) end,
      'places', case when n.been >= 10 then (select jsonb_object_agg(p.place, p.c) from (select place, count(*)::int as c from a, unnest(a.places) as place where been group by place) p) end)
    end
  from n;
$$;
revoke all on function public.mall_world_results() from public;
grant execute on function public.mall_world_results() to anon, authenticated, service_role;

insert into public.academy_quizzes (slug, advanced, answers, requires) values
  ('mall-world', false, '{0}' /* answers withheld */, null)
on conflict (slug) do nothing;
