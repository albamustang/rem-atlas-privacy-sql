-- 0095: your dream galaxy on your public profile, and an accent colour taken from it (tools plan,
-- profile extras, 20 Dec 2026).
-- The galaxy is a snapshot the owner chooses to publish: one star per dream (newest 160), holding
-- only where it sits on the spiral, how clear the dream was, its feeling's colour and whether it was
-- one of the most vivid. No words, dates, places, themes or ids. It is opt-in, stays as published
-- until the owner updates or removes it, and is cleared whenever the profile stops being public
-- (the owner's choice, a takedown or a suspension).

alter table public.profiles
  add column if not exists public_galaxy jsonb,
  add column if not exists public_galaxy_at timestamptz;

-- Only the allowed shape can be stored, so nothing else can be published through this column.
create or replace function public.valid_public_galaxy(j jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select j is null or (
    jsonb_typeof(j) = 'array'
    and jsonb_array_length(j) <= 160
    and not exists (
      select 1 from jsonb_array_elements(j) s
      where jsonb_typeof(s) <> 'object'
         or (select count(*) from jsonb_object_keys(s)) <> 5
         or jsonb_typeof(s->'f') <> 'number' or (s->>'f')::numeric not between 0 and 1
         or jsonb_typeof(s->'arm') <> 'number' or (s->>'arm')::numeric not in (0, 1)
         or jsonb_typeof(s->'clarity') <> 'number' or (s->>'clarity')::numeric not between 0 and 1
         or jsonb_typeof(s->'vivid') <> 'boolean'
         or jsonb_typeof(s->'colour') <> 'string'
         or (s->>'colour') not in ('#c7d2fe', '#818cf8', '#a78bfa', '#64748b', '#7dd3fc', '#f59e0b', '#ef6f6f')
    )
  );
$$;

alter table public.profiles drop constraint if exists profiles_public_galaxy_check;
alter table public.profiles add constraint profiles_public_galaxy_check check (public.valid_public_galaxy(public_galaxy));

-- New accent: 'galaxy' (the main colour of your own published galaxy). Members only, as before.
alter table public.profiles drop constraint if exists profiles_profile_accent_check;
alter table public.profiles add constraint profiles_profile_accent_check
  check (profile_accent in ('indigo', 'teal', 'rose', 'gold', 'ice', 'galaxy'));

-- 0087's guard, plus: a profile that stops being public loses its galaxy too.
create or replace function public.profiles_appearance_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if ((new.profile_bg is not null and new.profile_bg is distinct from old.profile_bg)
      or (new.profile_accent is not null and new.profile_accent is distinct from old.profile_accent)
      or (new.profile_bg_picture is not null and new.profile_bg_picture is distinct from old.profile_bg_picture))
     and public.member_tier(new.user_id) is null then
    raise exception 'profile backgrounds and accents are for members' using errcode = '42501';
  end if;
  if not new.profile_public then
    new.profile_bg_picture := null;
    new.public_galaxy := null;
    new.public_galaxy_at := null;
  elsif new.profile_bg_picture is not null and new.profile_bg_picture is distinct from old.profile_bg_picture then
    if exists (select 1 from public.suspended_users s where s.user_id = new.user_id)
       or not exists (
         select 1 from public.dream_pictures dp
         join public.dreams d on d.id = dp.dream_id
         where dp.id = new.profile_bg_picture and dp.user_id = new.user_id
           and dp.status = 'done' and dp.path is not null and not d.is_explicit
       ) then
      raise exception 'that painting cannot be shown on a profile' using errcode = '22023';
    end if;
  end if;
  if new.public_galaxy is distinct from old.public_galaxy then
    new.public_galaxy_at := case when new.public_galaxy is null then null else now() end;
  end if;
  return new;
end;
$$;

-- Same view as 0087 with the galaxy at the end (shown for anyone who published one).
create or replace view public.public_profiles with (security_invoker = off) as
select p.username, p.bio, p.avatar_seed, p.show_username_on_dreams, p.updated_at, p.avatar_pixels,
       public.member_tier(p.user_id) as member_tier,
       m.founding_number,
       case when public.member_tier(p.user_id) is not null then p.profile_bg end as profile_bg,
       p.profile_bg_dim,
       case when public.member_tier(p.user_id) is not null then p.profile_accent end as profile_accent,
       p.show_frame,
       case when public.member_tier(p.user_id) is not null then p.profile_bg_picture end as bg_picture,
       p.public_galaxy as galaxy
from public.profiles p
left join public.memberships m on m.user_id = p.user_id
where p.profile_public and p.username is not null;

grant select on public.public_profiles to anon, authenticated;
