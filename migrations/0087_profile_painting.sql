-- 0087: one of your own dream paintings as the background of your public profile (sweep item 16,
-- 1 Dec 2026; his decision: public, with a quiet report link and an Ofcom record section).
-- Paintings are private by default. Choosing one here is what makes that one painting public, and
-- only on a public profile. The file stays in the private bucket: the site serves it through its
-- own address, so no storage path (which contains the account id) is ever shown to anyone.

alter table public.profiles
  add column if not exists profile_bg_picture uuid references public.dream_pictures(id) on delete set null;

-- Choosing a stock background, an accent or a painting needs a membership; clearing is always
-- allowed. A painting must be your own, finished, and not of an explicit dream, and your profile
-- must be public. Whenever a profile stops being public (your own choice, or a takedown or
-- suspension, which both switch it off) the painting is removed from it, so it has to be chosen
-- again on purpose. Security definer so it can see the suspension list.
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
  return new;
end;
$$;

drop trigger if exists profiles_appearance_guard on public.profiles;
create trigger profiles_appearance_guard
  before update on public.profiles
  for each row execute function public.profiles_appearance_guard();

-- A dream that becomes explicit takes its painting off the profile.
create or replace function public.dreams_explicit_clears_profile_painting()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_explicit and not old.is_explicit then
    update public.profiles p set profile_bg_picture = null
    where p.user_id = new.user_id
      and p.profile_bg_picture in (select dp.id from public.dream_pictures dp where dp.dream_id = new.id);
  end if;
  return new;
end;
$$;

drop trigger if exists dreams_explicit_clears_profile_painting on public.dreams;
create trigger dreams_explicit_clears_profile_painting
  after update of is_explicit on public.dreams
  for each row execute function public.dreams_explicit_clears_profile_painting();

-- The public view says only that a painting is chosen (its id, never its path), and only while
-- the person is a member. New column at the end so the view can be replaced in place.
create or replace view public.public_profiles with (security_invoker = off) as
select p.username, p.bio, p.avatar_seed, p.show_username_on_dreams, p.updated_at, p.avatar_pixels,
       public.member_tier(p.user_id) as member_tier,
       m.founding_number,
       case when public.member_tier(p.user_id) is not null then p.profile_bg end as profile_bg,
       p.profile_bg_dim,
       case when public.member_tier(p.user_id) is not null then p.profile_accent end as profile_accent,
       p.show_frame,
       case when public.member_tier(p.user_id) is not null then p.profile_bg_picture end as bg_picture
from public.profiles p
left join public.memberships m on m.user_id = p.user_id
where p.profile_public and p.username is not null;

grant select on public.public_profiles to anon, authenticated;

-- Where the file is, for the server only (it fetches the picture and passes it on). Every rule is
-- checked again here, so a painting that no longer qualifies stops being served at once.
create or replace function public.profile_picture_path(p_username text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select dp.path
  from public.profiles p
  join public.dream_pictures dp on dp.id = p.profile_bg_picture
  join public.dreams d on d.id = dp.dream_id
  where p.username = p_username and p.profile_public
    and dp.user_id = p.user_id and dp.status = 'done' and dp.path is not null
    and not d.is_explicit
    and public.member_tier(p.user_id) is not null
    and not exists (select 1 from public.suspended_users s where s.user_id = p.user_id);
$$;
revoke all on function public.profile_picture_path(text) from public, anon, authenticated;
grant execute on function public.profile_picture_path(text) to service_role;
