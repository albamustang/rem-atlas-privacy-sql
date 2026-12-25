-- REM Atlas: profile appearance (tools plan batch 1, 21 Nov 2026; pre-approved by him).
-- Members choose a background picture (deep space, deep sea, aurora, misty forest, city lights,
-- moon), how dark it is, and an accent colour for their public profile. Everyone can show an avatar
-- frame earned by logging consistently (never by dream content). Run once in the Supabase SQL editor.

alter table profiles
  add column if not exists profile_bg text check (profile_bg in ('space', 'sea', 'aurora', 'forest', 'city', 'moon')),
  add column if not exists profile_bg_dim smallint not null default 60 check (profile_bg_dim between 20 and 90),
  add column if not exists profile_accent text check (profile_accent in ('indigo', 'teal', 'rose', 'gold', 'ice')),
  add column if not exists show_frame boolean not null default true;

-- Choosing a background or accent needs a membership; clearing them is always allowed. A lapsed
-- member keeps the setting, but the public view only shows it while they are a member.
create or replace function public.profiles_appearance_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if ((new.profile_bg is not null and new.profile_bg is distinct from old.profile_bg)
      or (new.profile_accent is not null and new.profile_accent is distinct from old.profile_accent))
     and public.member_tier(new.user_id) is null then
    raise exception 'profile backgrounds and accents are for members' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_appearance_guard on profiles;
create trigger profiles_appearance_guard
  before update on profiles
  for each row execute function public.profiles_appearance_guard();

-- The public view gains the appearance (members' choices only while they are members). New columns
-- go at the end so the view can be replaced in place.
create or replace view public_profiles with (security_invoker = off) as
select p.username, p.bio, p.avatar_seed, p.show_username_on_dreams, p.updated_at, p.avatar_pixels,
       public.member_tier(p.user_id) as member_tier,
       m.founding_number,
       case when public.member_tier(p.user_id) is not null then p.profile_bg end as profile_bg,
       p.profile_bg_dim,
       case when public.member_tier(p.user_id) is not null then p.profile_accent end as profile_accent,
       p.show_frame
from profiles p
left join memberships m on m.user_id = p.user_id
where p.profile_public and p.username is not null;

grant select on public_profiles to anon, authenticated;
