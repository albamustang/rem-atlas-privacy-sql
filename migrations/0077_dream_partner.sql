-- 0077: dream partner (tools plan, batch 9). One other person you choose, dream by dream, to share
-- with: a partner, a sibling, a close friend. Free for everyone, adults only (an 18+ confirmation
-- on both sides), and the other person must accept an invite link you send them yourself.
--
-- Locked: site_settings.partners_live = false until he has read the Online Safety record's section
-- on it (only admins can use it meanwhile). To launch:
--   update site_settings set value = true where key = 'partners_live';
--
-- Rules: one partner at a time; nothing is shared by pairing, each dream is shared by its owner and
-- can be taken back; explicit dreams can't be shared; suspended people can't pair or share, and
-- their dreams drop out; either person can end it at once, and every share on both sides is then
-- deleted, so nothing carries over to a later partner. The tables have no policies at all:
-- everything goes through the functions below.

insert into public.site_settings values ('partners_live', false) on conflict (key) do nothing;

create table if not exists public.partner_invites (
  code text primary key,
  user_id uuid not null unique references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days'
);
create table if not exists public.partnerships (
  a uuid primary key references auth.users(id) on delete cascade, -- the inviter
  b uuid not null unique references auth.users(id) on delete cascade, -- the one who accepted
  created_at timestamptz not null default now(),
  check (a <> b)
);
create table if not exists public.partner_shares (
  dream_id uuid primary key references public.dreams(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  shared_at timestamptz not null default now()
);
create index if not exists partner_shares_user_idx on public.partner_shares(user_id);
alter table public.partner_invites enable row level security;
alter table public.partnerships enable row level security;
alter table public.partner_shares enable row level security;
revoke all on public.partner_invites, public.partnerships, public.partner_shares from anon, authenticated;

-- However a partnership ends (either person ends it, or an account is deleted), both people's
-- shares go with it.
create or replace function public.partnerships_cleanup() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.partner_shares where user_id in (old.a, old.b);
  return old;
end $$;
drop trigger if exists partnerships_cleanup on public.partnerships;
create trigger partnerships_cleanup after delete on public.partnerships
  for each row execute function public.partnerships_cleanup();

create or replace function public.partners_open()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select value from public.site_settings where key = 'partners_live'), false)
         or exists (select 1 from public.site_admins a where a.user_id = auth.uid());
$$;

create or replace function public.partner_of(u uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select case when p.a = u then p.b else p.a end from public.partnerships p where p.a = u or p.b = u limit 1;
$$;

create or replace function public.partner_guard()
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'log in first'; end if;
  if not public.partners_open() then raise exception 'dream partners are not open yet'; end if;
  if exists (select 1 from public.suspended_users s where s.user_id = auth.uid()) then raise exception 'not allowed'; end if;
end $$;

-- Your invite code (one at a time, valid for 7 days, used once).
create or replace function public.partner_invite(over_18 boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare new_code text := encode(extensions.gen_random_bytes(9), 'hex');
begin
  perform public.partner_guard();
  if not over_18 then raise exception 'dream partners are for adults'; end if;
  if public.partner_of(auth.uid()) is not null then raise exception 'you already have a dream partner'; end if;
  delete from public.partner_invites where user_id = auth.uid();
  insert into public.partner_invites (code, user_id) values (new_code, auth.uid());
  return new_code;
end $$;

-- What an invite is, before accepting: who sent it (their username if they have one) and whether
-- it can still be used.
create or replace function public.partner_invite_info(p_code text)
returns table (name text, mine boolean, taken boolean)
language sql stable security definer set search_path = '' as $$
  select coalesce(p.username, 'someone you know'), i.user_id = auth.uid(), public.partner_of(i.user_id) is not null
  from public.partner_invites i left join public.profiles p on p.user_id = i.user_id
  where i.code = p_code and i.expires_at > now() and auth.uid() is not null;
$$;

create or replace function public.accept_partner(p_code text, over_18 boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare them uuid; me uuid := auth.uid();
begin
  perform public.partner_guard();
  if not over_18 then raise exception 'dream partners are for adults'; end if;
  select i.user_id into them from public.partner_invites i where i.code = p_code and i.expires_at > now();
  if them is null then raise exception 'this invite has expired'; end if;
  if them = me then raise exception 'that is your own invite'; end if;
  if public.partner_of(me) is not null then raise exception 'you already have a dream partner'; end if;
  if public.partner_of(them) is not null then raise exception 'they already have a dream partner'; end if;
  if exists (select 1 from public.suspended_users s where s.user_id = them)
     or exists (select 1 from public.friend_blocks b where (b.owner = me and b.blocked = them) or (b.owner = them and b.blocked = me)) then
    raise exception 'this invite cannot be used';
  end if;
  insert into public.partnerships (a, b) values (them, me);
  delete from public.partner_invites where user_id in (me, them);
end $$;

-- End it, at once, from either side. The trigger above deletes every share on both sides.
create or replace function public.end_partnership()
returns void language sql security definer set search_path = '' as $$
  delete from public.partnerships where a = auth.uid() or b = auth.uid();
$$;

-- Share one of your own dreams with your partner (never an explicit one), or take it back.
create or replace function public.share_with_partner(d uuid, p_on boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not p_on then
    delete from public.partner_shares where dream_id = d and user_id = auth.uid();
    return;
  end if;
  perform public.partner_guard();
  if public.partner_of(auth.uid()) is null then raise exception 'you have no dream partner yet'; end if;
  if not exists (select 1 from public.dreams where id = d and user_id = auth.uid() and not is_explicit) then raise exception 'that dream cannot be shared'; end if;
  insert into public.partner_shares (dream_id, user_id) values (d, auth.uid()) on conflict do nothing;
end $$;

-- Who my partner is and how much each of us has shared. No row if I have none.
create or replace function public.my_partner()
returns table (name text, since date, i_shared int, they_shared int)
language sql stable security definer set search_path = '' as $$
  select coalesce(p.username, 'your partner'), x.created_at::date,
         (select count(*)::int from public.partner_shares s where s.user_id = auth.uid()),
         (select count(*)::int from public.partner_shares s join public.dreams d on d.id = s.dream_id
          where s.user_id = public.partner_of(auth.uid()) and not d.is_explicit
            and not exists (select 1 from public.moderation_holds h where h.dream_id = d.id))
  from public.partnerships x left join public.profiles p on p.user_id = public.partner_of(auth.uid())
  where x.a = auth.uid() or x.b = auth.uid();
$$;

-- The dreams the two of us have shared with each other, newest night first. The owner's own
-- words; held dreams and a suspended person's dreams drop out.
create or replace function public.partner_feed()
returns table (dream_id uuid, mine boolean, dream_date date, emotion text, description text, keywords text[])
language sql stable security definer set search_path = '' as $$
  select d.id, s.user_id = auth.uid(), d.dream_date, d.emotion, d.description, d.keywords
  from public.partner_shares s
  join public.dreams d on d.id = s.dream_id
  where public.partner_of(auth.uid()) is not null
    and s.user_id in (auth.uid(), public.partner_of(auth.uid()))
    and not d.is_explicit
    and not exists (select 1 from public.suspended_users u where u.user_id = s.user_id)
    and not exists (select 1 from public.moderation_holds h where h.dream_id = d.id)
  order by d.dream_date desc, s.shared_at desc
  limit 300;
$$;

-- Is this dream of mine shared with my partner? (For the button on the dream card.)
create or replace function public.dream_partner_shared(d uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.partner_shares s where s.dream_id = d and s.user_id = auth.uid());
$$;

do $$
declare f text;
begin
  foreach f in array array[
    'partnerships_cleanup()', 'partner_of(uuid)', 'partner_guard()', 'partners_open()', 'partner_invite(boolean)', 'partner_invite_info(text)',
    'accept_partner(text, boolean)', 'end_partnership()', 'share_with_partner(uuid, boolean)', 'my_partner()', 'partner_feed()', 'dream_partner_shared(uuid)'
  ] loop
    execute format('revoke all on function public.%s from public, anon', f);
    if f not in ('partnerships_cleanup()', 'partner_of(uuid)', 'partner_guard()') then execute format('grant execute on function public.%s to authenticated', f); end if;
  end loop;
end $$;

-- Reporting: you can report a dream your partner shared with you (it goes to the same inbox).
-- Same as 0060's version, plus the partner branch.
create or replace function public.report_content(p_kind text, p_dream uuid, p_username text, p_reason text, p_note text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  owner uuid;
  shown text;
  me uuid := auth.uid();
begin
  if p_kind = 'dream' then
    select d.user_id, coalesce(d.public_description, '') into owner, shown
    from public.dreams d where d.id = p_dream and not d.is_private;
    -- 0060: or a dream shared in one of the reporter's circles (private dreams included).
    if owner is null then
      select d.user_id, d.description into owner, shown
      from public.dreams d
      where d.id = p_dream
        and exists (select 1 from public.circle_shares s join public.circle_members m on m.circle_id = s.circle_id
                    where s.dream_id = p_dream and m.user_id = me);
    end if;
    -- 0077: or a dream the reporter's dream partner shared with them.
    if owner is null and me is not null then
      select d.user_id, d.description into owner, shown
      from public.dreams d
      where d.id = p_dream
        and exists (select 1 from public.partner_shares s where s.dream_id = p_dream and s.user_id = public.partner_of(me));
    end if;
  elsif p_kind = 'profile' then
    select p.user_id, concat('@', p.username, ': ', p.bio) into owner, shown
    from public.profiles p where p.username = lower(p_username) and p.profile_public;
  elsif p_kind = 'patron' then
    select p.user_id, p.founder_name into owner, shown
    from public.profiles p where p.founder_name = p_username and p.founder_listed limit 1;
  elsif p_kind = 'comment' then -- p_dream carries the comment's id
    select c.user_id, c.body into owner, shown from public.dream_comments c where c.id = p_dream;
  end if;
  if owner is null then return false; end if;
  if (select count(*) from public.content_reports r
      where r.created_at > now() - interval '1 day' and r.reporter_id is not distinct from me) >= (case when me is null then 200 else 20 end) then
    return false;
  end if;
  if me is not null and exists (
    select 1 from public.content_reports r
    where r.reporter_id = me and r.status = 'new' and r.reported_user = owner and r.kind = p_kind
      and r.dream_id is not distinct from (case when p_kind = 'dream' then p_dream end)
      and r.comment_id is not distinct from (case when p_kind = 'comment' then p_dream end)
  ) then
    return true;
  end if;
  insert into public.content_reports (reporter_id, kind, dream_id, comment_id, reported_user, snapshot, reason, note)
  values (me, p_kind, case when p_kind = 'dream' then p_dream end, case when p_kind = 'comment' then p_dream end, owner, shown, p_reason, nullif(left(trim(p_note), 500), ''));
  if p_kind = 'comment' and (select count(distinct r.reporter_id) from public.content_reports r where r.comment_id = p_dream) >= 3 then
    update public.dream_comments set hidden_at = now() where id = p_dream;
  end if;
  return true;
end;
$$;
