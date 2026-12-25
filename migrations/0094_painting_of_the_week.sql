-- 0094: painting of the week. A person may offer one of their own dream paintings; an admin looks
-- at the offers and picks one a week (by eye, never by votes or popularity). The public sees the
-- painting, the dream's feeling and the month only: no dream text, no name, no place. Taking an
-- offer back removes it from the page and the archive at once (cascade). Paintings of explicit
-- dreams, and anyone suspended, never show. Safe to run twice.

create table if not exists public.painting_offers (
  picture_id uuid primary key references public.dream_pictures(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  offered_at timestamptz not null default now()
);
alter table public.painting_offers enable row level security;
revoke all on public.painting_offers from public, anon, authenticated;

create table if not exists public.painting_weeks (
  week date primary key check (extract(isodow from week) = 1),
  picture_id uuid not null unique references public.painting_offers(picture_id) on delete cascade,
  chosen_at timestamptz not null default now()
);
alter table public.painting_weeks enable row level security;
revoke all on public.painting_weeks from public, anon, authenticated;

-- Offer a painting, or take the offer back. Own finished paintings only, never of an explicit dream.
create or replace function public.offer_painting(p_picture uuid, p_on boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid();
begin
  if me is null then return false; end if;
  if not p_on then
    delete from public.painting_offers where picture_id = p_picture and user_id = me;
    return true;
  end if;
  if not exists (
    select 1 from public.dream_pictures dp join public.dreams d on d.id = dp.dream_id
    where dp.id = p_picture and dp.user_id = me and dp.status = 'done' and dp.path is not null and not d.is_explicit
  ) or exists (select 1 from public.suspended_users s where s.user_id = me) then
    return false;
  end if;
  insert into public.painting_offers (picture_id, user_id) values (p_picture, me) on conflict do nothing;
  return true;
end $$;
revoke all on function public.offer_painting(uuid, boolean) from public, anon;
grant execute on function public.offer_painting(uuid, boolean) to authenticated;

create or replace function public.my_painting_offers()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select picture_id from public.painting_offers where user_id = auth.uid();
$$;
revoke all on function public.my_painting_offers() from public, anon;
grant execute on function public.my_painting_offers() to authenticated;

-- What can show: offer still there, painting finished, dream not explicit, owner not suspended.
create or replace function public.painting_shows(p_picture uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.painting_offers o
    join public.dream_pictures dp on dp.id = o.picture_id
    join public.dreams d on d.id = dp.dream_id
    where o.picture_id = p_picture and dp.status = 'done' and dp.path is not null and not d.is_explicit
      and not exists (select 1 from public.suspended_users s where s.user_id = o.user_id)
  );
$$;
revoke all on function public.painting_shows(uuid) from public, anon, authenticated;

-- Admins: the offers waiting, newest first, with the week each was chosen for (if any).
create or replace function public.admin_painting_offers()
returns table (picture_id uuid, emotion text, offered_at timestamptz, week date)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_site_admin() then return; end if;
  return query
    select o.picture_id, d.emotion, o.offered_at, w.week
    from public.painting_offers o
    join public.dream_pictures dp on dp.id = o.picture_id
    join public.dreams d on d.id = dp.dream_id
    left join public.painting_weeks w on w.picture_id = o.picture_id
    where public.painting_shows(o.picture_id)
    order by o.offered_at desc
    limit 200;
end $$;
revoke all on function public.admin_painting_offers() from public, anon;
grant execute on function public.admin_painting_offers() to authenticated;

-- Admins: pick a painting for the week starting Monday p_week (replaces that week's pick).
create or replace function public.choose_painting_week(p_picture uuid, p_week date)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_site_admin() or extract(isodow from p_week) <> 1 or not public.painting_shows(p_picture) then
    return false;
  end if;
  delete from public.painting_weeks where picture_id = p_picture;
  insert into public.painting_weeks (week, picture_id) values (p_week, p_picture)
  on conflict (week) do update set picture_id = excluded.picture_id, chosen_at = now();
  return true;
end $$;
revoke all on function public.choose_painting_week(uuid, date) from public, anon;
grant execute on function public.choose_painting_week(uuid, date) to authenticated;

-- Anyone: the weeks so far (up to this week), with the feeling and month of the dream only.
create or replace function public.public_painting_weeks()
returns table (week date, emotion text, dream_month text)
language sql stable security definer set search_path = '' as $$
  select w.week, d.emotion, to_char(d.dream_date, 'YYYY-MM')
  from public.painting_weeks w
  join public.dream_pictures dp on dp.id = w.picture_id
  join public.dreams d on d.id = dp.dream_id
  where w.week <= (now() at time zone 'Europe/London')::date and public.painting_shows(w.picture_id)
  order by w.week desc
  limit 104;
$$;
revoke all on function public.public_painting_weeks() from public;
grant execute on function public.public_painting_weeks() to anon, authenticated;

-- The server only: the stored file for a week (the path holds the account id, so it never reaches a visitor).
create or replace function public.painting_week_path(p_week date)
returns text language sql stable security definer set search_path = '' as $$
  select dp.path from public.painting_weeks w join public.dream_pictures dp on dp.id = w.picture_id
  where w.week = p_week and w.week <= (now() at time zone 'Europe/London')::date and public.painting_shows(w.picture_id);
$$;
revoke all on function public.painting_week_path(date) from public, anon, authenticated;
grant execute on function public.painting_week_path(date) to service_role;

-- The server only, for the admin page's previews: an offered painting's file.
create or replace function public.painting_offer_path(p_picture uuid)
returns text language sql stable security definer set search_path = '' as $$
  select dp.path from public.painting_offers o join public.dream_pictures dp on dp.id = o.picture_id
  where o.picture_id = p_picture and public.painting_shows(o.picture_id);
$$;
revoke all on function public.painting_offer_path(uuid) from public, anon, authenticated;
grant execute on function public.painting_offer_path(uuid) to service_role;
