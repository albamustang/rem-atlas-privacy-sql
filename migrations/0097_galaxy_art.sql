-- 0097: your dream galaxy, painted (his pick, 22 Dec 2026; mockup
-- claude.ai/artifact/7yseLBQEGYkK1w5W755d8P#galaxy-art). Members ask for a painting of their own
-- galaxy in one of three styles; only the galaxy's shape, its colours and up to three safe theme
-- words go to the image model, never dream text. A finished painting can be the background of a
-- public profile. 2 a week for members, 5 for patrons; a failed or stuck (5 min) one is given back.
-- Safe to run twice.

create table if not exists public.galaxy_art (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  style text not null check (style in ('cosmos', 'divine', 'myth')),
  status text not null default 'pending' check (status in ('pending', 'done', 'failed')),
  path text,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index if not exists galaxy_art_user_idx on public.galaxy_art(user_id, created_at desc);
alter table public.galaxy_art enable row level security;
drop policy if exists "owner reads own galaxy art" on public.galaxy_art;
create policy "owner reads own galaxy art" on public.galaxy_art for select using (auth.uid() = user_id);
revoke all on public.galaxy_art from anon, authenticated;
grant select on public.galaxy_art to authenticated;
grant select, insert, update, delete on public.galaxy_art to service_role;

create or replace function public.galaxy_art_left()
returns int
language sql stable security definer set search_path = '' as $$
  select greatest(0,
    (case public.member_tier(auth.uid()) when 'patron' then 5 when 'member' then 2 else 0 end)
    - (select count(*)::int from public.galaxy_art g
       where g.user_id = auth.uid() and g.created_at > now() - interval '7 days'
         and (g.status = 'done' or (g.status = 'pending' and g.created_at > now() - interval '5 minutes'))));
$$;
revoke all on function public.galaxy_art_left() from public, anon;
grant execute on function public.galaxy_art_left() to authenticated;

create or replace function public.start_galaxy_art(p_style text)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if public.member_tier(auth.uid()) is null then raise exception 'members only' using errcode = '42501'; end if;
  if exists (select 1 from public.suspended_users s where s.user_id = auth.uid()) then
    raise exception 'suspended' using errcode = '42501';
  end if;
  if p_style not in ('cosmos', 'divine', 'myth') then raise exception 'unknown style' using errcode = '22023'; end if;
  if exists (select 1 from public.galaxy_art g where g.user_id = auth.uid() and g.status = 'pending'
             and g.created_at > now() - interval '5 minutes') then
    raise exception 'one at a time' using errcode = 'RA409';
  end if;
  if public.galaxy_art_left() < 1 then raise exception 'weekly limit' using errcode = 'RA429'; end if;
  insert into public.galaxy_art (user_id, style) values (auth.uid(), p_style) returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.start_galaxy_art(text) from public, anon;
grant execute on function public.start_galaxy_art(text) to authenticated;

-- The chosen painting behind the public profile. Members only, your own finished painting, and the
-- profile must be public; it is dropped when the profile goes private.
alter table public.profiles add column if not exists profile_bg_art uuid references public.galaxy_art(id) on delete set null;

create or replace function public.profiles_galaxy_art_guard()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.profile_public is distinct from true then
    new.profile_bg_art := null;
  elsif new.profile_bg_art is not null and new.profile_bg_art is distinct from old.profile_bg_art then
    if public.member_tier(new.user_id) is null then
      raise exception 'members only' using errcode = '42501';
    end if;
    if not exists (select 1 from public.galaxy_art g where g.id = new.profile_bg_art
                   and g.user_id = new.user_id and g.status = 'done' and g.path is not null) then
      raise exception 'not your painting' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists profiles_galaxy_art_guard on public.profiles;
create trigger profiles_galaxy_art_guard before update on public.profiles
  for each row execute function public.profiles_galaxy_art_guard();

-- Whether a public profile shows a galaxy painting (anyone may ask; returns a short version tag
-- only), and where the file is (the server only).
create or replace function public.profile_galaxy_art(p_username text)
returns text
language sql stable security definer set search_path = '' as $$
  select left(g.id::text, 8)
  from public.profiles p join public.galaxy_art g on g.id = p.profile_bg_art
  where p.username = p_username and p.profile_public and g.user_id = p.user_id and g.status = 'done'
    and public.member_tier(p.user_id) is not null
    and not exists (select 1 from public.suspended_users s where s.user_id = p.user_id);
$$;
grant execute on function public.profile_galaxy_art(text) to anon, authenticated;

create or replace function public.profile_galaxy_art_path(p_username text)
returns text
language sql stable security definer set search_path = '' as $$
  select g.path
  from public.profiles p join public.galaxy_art g on g.id = p.profile_bg_art
  where p.username = p_username and p.profile_public and g.user_id = p.user_id and g.status = 'done'
    and g.path is not null and public.member_tier(p.user_id) is not null
    and not exists (select 1 from public.suspended_users s where s.user_id = p.user_id);
$$;
revoke all on function public.profile_galaxy_art_path(text) from public, anon, authenticated;
grant execute on function public.profile_galaxy_art_path(text) to service_role;
