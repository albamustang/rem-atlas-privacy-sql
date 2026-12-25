-- REM Atlas: AI limits rebalanced (his decision, 26 November 2026).
-- AI avatars and avatar edits per rolling 7 days: free 1, member 5, patron 15 (was 3/15/30).
-- Dream profiles: free 1 per 7 days, members 3 per 24 hours, patrons 10 per 24 hours (members were 10).
-- Picture edits per original painting: patrons 4, everyone else 2.
-- Weekly counters for use_theme_finder-style caps (free tidies: 3 a week).

create or replace function public.avatar_generations_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  weekly int := case public.member_tier(new.user_id) when 'patron' then 15 when 'member' then 5 else 1 end;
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
  allowed int := case tier when 'patron' then 10 when 'member' then 3 else 1 end;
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

-- Edits allowed on one original painting.
create or replace function public.dream_picture_edit_limit(uid uuid)
returns int language sql stable security definer set search_path = '' as $$
  select case public.member_tier(uid) when 'patron' then 4 else 2 end;
$$;
revoke all on function public.dream_picture_edit_limit(uuid) from public, anon;
grant execute on function public.dream_picture_edit_limit(uuid) to authenticated;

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
  if public.dream_picture_edits_used(root) >= public.dream_picture_edit_limit(uid) then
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

-- Weekly cap: same table as 0081, rows dated to the Monday of the week. Daily rows are still
-- removed after 2 days; weekly rows are kept 8 days.
create or replace function public.use_weekly_cap(p_who text, p_limit int, p_site_limit int)
returns int language plpgsql security definer set search_path = public as $$
declare mine int; site int; wk date := date_trunc('week', current_date)::date; key text := 'week:' || p_who;
begin
  delete from theme_finder_uses where who like 'week:%' and day < current_date - 8;
  select n into mine from theme_finder_uses where who = key and day = wk;
  select n into site from theme_finder_uses where who = 'week:site' and day = wk;
  if coalesce(mine, 0) >= p_limit or coalesce(site, 0) >= p_site_limit then return -1; end if;
  insert into theme_finder_uses (who, day, n) values (key, wk, 1)
    on conflict (who, day) do update set n = theme_finder_uses.n + 1;
  insert into theme_finder_uses (who, day, n) values ('week:site', wk, 1)
    on conflict (who, day) do update set n = theme_finder_uses.n + 1;
  return p_limit - coalesce(mine, 0) - 1;
end $$;
revoke all on function public.use_weekly_cap(text, int, int) from public, anon, authenticated;
grant execute on function public.use_weekly_cap(text, int, int) to service_role;

-- 0081's daily cleanup must not remove weekly rows early.
create or replace function use_theme_finder(p_who text, p_limit int, p_site_limit int)
returns int language plpgsql security definer set search_path = public as $$
declare mine int; site int;
begin
  delete from theme_finder_uses where who not like 'week:%' and day < current_date - 2;
  select n into mine from theme_finder_uses where who = p_who and day = current_date;
  select n into site from theme_finder_uses where who = 'site' and day = current_date;
  if coalesce(mine, 0) >= p_limit or coalesce(site, 0) >= p_site_limit then return -1; end if;
  insert into theme_finder_uses (who, day, n) values (p_who, current_date, 1)
    on conflict (who, day) do update set n = theme_finder_uses.n + 1;
  insert into theme_finder_uses (who, day, n) values ('site', current_date, 1)
    on conflict (who, day) do update set n = theme_finder_uses.n + 1;
  return p_limit - coalesce(mine, 0) - 1;
end $$;
revoke all on function use_theme_finder(text, int, int) from public, anon, authenticated;
grant execute on function use_theme_finder(text, int, int) to service_role;
