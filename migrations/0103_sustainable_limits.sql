-- 0103: limits a membership can always pay for (his yes, 25 December 2026; docs/limits-proposal.md).
-- Run once in the Supabase SQL editor. Safe to run twice. Nothing anyone has made is deleted.
--
--                       free     member   patron     (was)
-- paintings a week      1        8        25         1 / 15 / 40
-- edits a week          1        3        15         2, 2 or 4 on every painting
-- galaxy paintings      -        1        3          2 / 5 a week
-- avatars a week        1        3        8          1 / 5 / 15
-- dream profiles        1/week   1/day    2/day      1 a week / 3 / 10 a day
--
-- Edits are now one weekly allowance across all your paintings (rolling 7 days) instead of a number
-- on each painting. Attempts that fail are still given back.

create or replace function public.dream_picture_limit(uid uuid)
returns int language sql stable security definer set search_path = '' as $$
  select case public.member_tier(uid) when 'patron' then 25 when 'member' then 8 else 1 end;
$$;
revoke all on function public.dream_picture_limit(uuid) from public, anon, authenticated;

-- Edits a week.
create or replace function public.dream_picture_edit_limit(uid uuid)
returns int language sql stable security definer set search_path = '' as $$
  select case public.member_tier(uid) when 'patron' then 15 when 'member' then 3 else 1 end;
$$;
revoke all on function public.dream_picture_edit_limit(uuid) from public, anon;
grant execute on function public.dream_picture_edit_limit(uuid) to authenticated;

create or replace function public.dream_picture_edits_left()
returns int language sql stable security definer set search_path = '' as $$
  select greatest(0, public.dream_picture_edit_limit(auth.uid()) - (
    select count(*)::int from public.dream_pictures e
    where e.user_id = auth.uid()
      and e.edited_from is not null
      and e.created_at > now() - interval '7 days'
      and (e.status = 'done' or (e.status = 'pending' and e.created_at > now() - interval '5 minutes'))
  ));
$$;
revoke all on function public.dream_picture_edits_left() from public, anon;
grant execute on function public.dream_picture_edits_left() to authenticated;

create or replace function public.start_dream_picture_edit(p_picture uuid, p_note text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  src record;
  root uuid;
  new_id uuid;
begin
  if uid is null then
    raise exception 'log in first' using errcode = '42501';
  end if;
  select p.id, p.dream_id, p.edited_from, p.status into src from public.dream_pictures p where p.id = p_picture and p.user_id = uid;
  if src.id is null or src.status <> 'done' then
    raise exception 'not your picture' using errcode = '42501';
  end if;
  if exists (select 1 from public.dreams where id = src.dream_id and is_explicit) then
    raise exception 'explicit dreams are not painted' using errcode = 'P0001';
  end if;
  if p_note is null or char_length(btrim(p_note)) not between 3 and 200 then
    raise exception 'describe the change' using errcode = 'P0001';
  end if;
  root := coalesce(src.edited_from, src.id);
  perform pg_advisory_xact_lock(hashtext('dream_picture:' || uid::text));
  if exists (select 1 from public.dream_pictures where user_id = uid and status = 'pending' and created_at > now() - interval '5 minutes') then
    raise exception 'already painting' using errcode = 'P0001';
  end if;
  if public.dream_picture_edits_left() < 1 then
    raise exception 'no edits left' using errcode = 'P0001';
  end if;
  perform pg_advisory_xact_lock(hashtext('dream_picture:site'));
  if (select count(*) from public.dream_pictures
      where created_at > now() - interval '1 day'
        and (status = 'done' or (status = 'pending' and created_at > now() - interval '5 minutes'))) >= 500 then
    raise exception 'site limit reached' using errcode = 'P0001';
  end if;
  insert into public.dream_pictures (user_id, dream_id, edited_from, edit_note)
  values (uid, src.dream_id, root, btrim(p_note)) returning id into new_id;
  return new_id;
end;
$$;
revoke all on function public.start_dream_picture_edit(uuid, text) from public, anon;
grant execute on function public.start_dream_picture_edit(uuid, text) to authenticated;

create or replace function public.avatar_generations_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  weekly int := case public.member_tier(new.user_id) when 'patron' then 8 when 'member' then 3 else 1 end;
begin
  if public.is_unsuitable_text(new.prompt) then
    raise exception 'avatar prompt contains unsuitable words';
  end if;
  if (select count(*) from public.avatar_generations
      where user_id = new.user_id
        and created_at > now() - interval '7 days'
        and (pixels is not null or created_at > now() - interval '5 minutes')) >= weekly then
    raise exception 'weekly AI avatar limit reached' using errcode = 'P0429';
  end if;
  new.created_at := now();
  return new;
end;
$$;

create or replace function public.dream_profiles_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  tier text := public.member_tier(new.user_id);
  allowed int := case tier when 'patron' then 2 when 'member' then 1 else 1 end;
  span interval := case when tier is not null then interval '24 hours' else interval '7 days' end;
begin
  if (select count(*) from public.dream_profiles
      where user_id = new.user_id and created_at > now() - span) >= allowed then
    raise exception 'dream profile limit reached' using errcode = 'P0429';
  end if;
  new.created_at := now();
  return new;
end;
$$;

create or replace function public.galaxy_art_left()
returns int
language sql stable security definer set search_path = '' as $$
  select greatest(0,
    (case public.member_tier(auth.uid()) when 'patron' then 3 when 'member' then 1 else 0 end)
    - (select count(*)::int from public.galaxy_art g
       where g.user_id = auth.uid() and g.created_at > now() - interval '7 days'
         and (g.status = 'done' or (g.status = 'pending' and g.created_at > now() - interval '5 minutes'))));
$$;
revoke all on function public.galaxy_art_left() from public, anon;
grant execute on function public.galaxy_art_left() to authenticated;
