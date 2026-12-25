-- 0078: edit a dream painting, and go back to an earlier version (his asks, 23 Nov 2026).
-- Run once in the Supabase SQL editor. Safe to run twice.
--
-- * Edits: describe a change to a painting and the image model edits that picture. Each original
--   painting allows 2 edits (counted across all its versions). Edits don't use the weekly
--   painting allowance, but they do count towards the site's daily limit and are one at a time.
-- * Versions: every painting of a dream is kept as before; the one shown is the one most recently
--   chosen (shown_at), so going back is choosing an older one again. Nothing is deleted.

alter table public.dream_pictures add column if not exists edited_from uuid references public.dream_pictures(id) on delete cascade;
alter table public.dream_pictures add column if not exists edit_note text check (edit_note is null or char_length(edit_note) between 1 and 200);
alter table public.dream_pictures add column if not exists shown_at timestamptz;
update public.dream_pictures set shown_at = coalesce(finished_at, created_at) where shown_at is null;
alter table public.dream_pictures alter column shown_at set default now();
create index if not exists dream_pictures_edited_from_idx on public.dream_pictures (edited_from);

-- Edits never use the weekly allowance: count only original paintings.
create or replace function public.dream_pictures_left()
returns int
language sql
stable
security definer
set search_path = ''
as $$
  select greatest(0, public.dream_picture_limit(auth.uid()) - (
    select count(*)::int from public.dream_pictures
    where user_id = auth.uid()
      and edited_from is null
      and created_at > now() - interval '7 days'
      and (status = 'done' or (status = 'pending' and created_at > now() - interval '5 minutes'))
  ));
$$;
revoke all on function public.dream_pictures_left() from public, anon;
grant execute on function public.dream_pictures_left() to authenticated;

-- Edits used on a painting (pass any version: edits are counted against its original).
create or replace function public.dream_picture_edits_used(p_picture uuid)
returns int
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::int from public.dream_pictures e
  where e.edited_from = (select coalesce(p.edited_from, p.id) from public.dream_pictures p where p.id = p_picture and p.user_id = auth.uid())
    and (e.status = 'done' or (e.status = 'pending' and e.created_at > now() - interval '5 minutes'));
$$;
revoke all on function public.dream_picture_edits_used(uuid) from public, anon;
grant execute on function public.dream_picture_edits_used(uuid) to authenticated;

-- Reserve one edit of one of your own finished paintings. Returns the new row's id.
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
  if public.dream_picture_edits_used(root) >= 2 then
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

-- Show this version of a painting again (going back to an earlier one).
create or replace function public.show_dream_picture(p_picture uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.dream_pictures set shown_at = now()
  where id = p_picture and user_id = auth.uid() and status = 'done';
$$;
revoke all on function public.show_dream_picture(uuid) from public, anon;
grant execute on function public.show_dream_picture(uuid) to authenticated;
