-- REM Atlas 0102: reactions on everything shared publicly from a profile, not only dreams, and why a
-- painting failed. Run once in the Supabase SQL editor. Safe to run twice; no data is removed.
--
-- shared_reactions covers: 'galaxy' (a published dream galaxy), 'background' (a dream painting or
-- painted galaxy shown behind a profile) and 'week' (painting of the week). Same rules as reactions
-- on dreams: a fixed set, never your own, one of each per person, the public sees counts only.
-- `ref` ties a reaction to the picture it was given to, so changing the picture starts afresh.

create table if not exists public.shared_reactions (
  item text not null check (item in ('galaxy', 'background', 'week')),
  owner uuid not null references auth.users(id) on delete cascade,
  ref text not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('dreamt_too', 'vivid', 'unsettling', 'beautiful', 'curious')),
  created_at timestamptz not null default now(),
  primary key (item, owner, ref, user_id, kind)
);
alter table public.shared_reactions enable row level security;
revoke all on public.shared_reactions from public, anon, authenticated;
drop policy if exists "people read their own shared reactions" on public.shared_reactions;
create policy "people read their own shared reactions" on public.shared_reactions for select to authenticated using (auth.uid() = user_id);
-- For the data download. The owner's id is left out: it isn't theirs to see.
grant select (item, kind, user_id, created_at) on public.shared_reactions to authenticated;

-- What a public address points at now, or nothing if it isn't public. Never callable from outside:
-- it holds account ids.
create or replace function public.shared_item(p_item text, p_key text)
returns table (owner uuid, ref text)
language sql stable security definer set search_path = '' as $$
  select p.user_id, 'galaxy' from public.profiles p
  where p_item = 'galaxy' and p.username = p_key and p.profile_public and p.public_galaxy is not null
    and not exists (select 1 from public.suspended_users s where s.user_id = p.user_id)
  union all
  select p.user_id, coalesce(g.id, p.profile_bg_picture)::text from public.profiles p
  left join public.galaxy_art g on g.id = p.profile_bg_art and g.user_id = p.user_id and g.status = 'done'
  where p_item = 'background' and p.username = p_key and p.profile_public and coalesce(g.id, p.profile_bg_picture) is not null
    and public.member_tier(p.user_id) is not null
    and not exists (select 1 from public.suspended_users s where s.user_id = p.user_id)
  union all
  select o.user_id, w.picture_id::text from public.painting_weeks w join public.painting_offers o on o.picture_id = w.picture_id
  where p_item = 'week' and w.week::text = p_key and w.week <= (now() at time zone 'Europe/London')::date
    and public.painting_shows(w.picture_id);
$$;
revoke all on function public.shared_item(text, text) from public, anon, authenticated;

-- Counts, your own reactions, and whether the thing is yours. Never who reacted.
create or replace function public.shared_reaction_state(p_item text, p_key text)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'own', coalesce(i.owner = auth.uid(), false),
    'counts', coalesce((select jsonb_object_agg(c.kind, c.n) from (
      select r.kind, count(*)::int as n from public.shared_reactions r
      where r.item = p_item and r.owner = i.owner and r.ref = i.ref group by r.kind) c), '{}'::jsonb),
    'mine', coalesce((select jsonb_agg(r.kind) from public.shared_reactions r
      where r.item = p_item and r.owner = i.owner and r.ref = i.ref and r.user_id = auth.uid()), '[]'::jsonb))
  from public.shared_item(p_item, p_key) i;
$$;
revoke all on function public.shared_reaction_state(text, text) from public;
grant execute on function public.shared_reaction_state(text, text) to anon, authenticated;

create or replace function public.react_shared(p_item text, p_key text, p_kind text, p_on boolean)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); i record; added int;
begin
  if me is null then return false; end if;
  select * into i from public.shared_item(p_item, p_key);
  if i.owner is null or i.owner = me then return false; end if;
  if p_kind is null or p_kind not in ('dreamt_too', 'vivid', 'unsettling', 'beautiful', 'curious') then return false; end if;
  if not p_on then
    delete from public.shared_reactions r where r.item = p_item and r.owner = i.owner and r.ref = i.ref and r.user_id = me and r.kind = p_kind;
    return true;
  end if;
  insert into public.shared_reactions (item, owner, ref, user_id, kind) values (p_item, i.owner, i.ref, me, p_kind) on conflict do nothing;
  get diagnostics added = row_count;
  -- One line in the bell, at most once a day for each thing, never saying who.
  if added > 0
    and not exists (select 1 from public.friend_blocks b where b.owner = i.owner and b.blocked = me)
    and not exists (select 1 from public.notifications n where n.user_id = i.owner and n.kind = 'reaction'
      and n.detail = 'item:' || p_item and (n.read_at is null or n.created_at > now() - interval '1 day')) then
    perform public.notify(i.owner, 'reaction', 'item:' || p_item, case when p_item = 'week' then '/painting-of-the-week' else '/u/' || p_key end);
  end if;
  return true;
end $$;
revoke all on function public.react_shared(text, text, text, boolean) from public, anon;
grant execute on function public.react_shared(text, text, text, boolean) to authenticated;

-- Why a painting failed, so the page can say something useful after working in the background.
alter table public.dream_pictures add column if not exists fail_reason text;
alter table public.dream_pictures drop constraint if exists dream_pictures_fail_reason_check;
alter table public.dream_pictures add constraint dream_pictures_fail_reason_check check (fail_reason in ('unpaintable', 'refused', 'error'));
