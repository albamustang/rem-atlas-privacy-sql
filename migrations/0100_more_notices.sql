-- 0100: the bell tells you about much more (23 Dec 2026).
-- Same rules as 0065: rows are written only by the database or the server key, hold no dream or
-- comment text, and never go to a phone unless that kind is ticked. Calm on purpose: each thing is
-- said once, several of the same thing become one line, and nothing is ever about a missed night.

do $$
declare r record;
begin
  for r in
    select conrelid::regclass as tbl, conname from pg_constraint
    where contype = 'c' and conrelid in ('public.notifications'::regclass, 'public.profiles'::regclass)
      and (pg_get_constraintdef(oid) like '%circle_invite%' or conname = 'notifications_link_check')
  loop
    execute format('alter table %s drop constraint %I', r.tbl, r.conname);
  end loop;
end $$;
-- Links may now name a tab (/patterns?tab=changes). Still only our own pages: one slash at the start.
alter table public.notifications add constraint notifications_link_check
  check (link = '/' or link ~ '^/[a-z0-9_-][a-z0-9/_-]*(\?[a-z0-9=&_-]+)?$');
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('comment', 'bottle_reaction', 'friend_request', 'friend_accepted', 'circle_join', 'circle_invite', 'partner_accepted',
    'reaction', 'circle_share', 'partner_share', 'award', 'progress', 'membership', 'painting_chosen', 'reply', 'access', 'news'));
alter table public.profiles add constraint profiles_push_kinds_check
  check (push_kinds <@ array['comment', 'bottle_reaction', 'friend_request', 'friend_accepted', 'circle_join', 'circle_invite', 'partner_accepted',
    'reaction', 'circle_share', 'partner_share', 'award', 'progress', 'membership', 'painting_chosen', 'reply', 'access', 'news']);

-- What has already been said, so it is said once even after an old notice is trimmed.
create table if not exists public.notice_log (
  user_id uuid not null references auth.users(id) on delete cascade,
  key text not null check (char_length(key) <= 80),
  at timestamptz not null default now(),
  primary key (user_id, key)
);
alter table public.notice_log enable row level security; -- no policies: functions only
revoke all on public.notice_log from anon, authenticated;
create table if not exists public.announcements (
  key text primary key check (char_length(key) between 3 and 60),
  at timestamptz not null default now()
);
alter table public.announcements enable row level security;
revoke all on public.announcements from anon, authenticated;

create or replace function public.notify_once(p_user uuid, p_key text, p_kind text, p_detail text, p_link text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.notice_log (user_id, key) values (p_user, p_key) on conflict do nothing;
  if found then perform public.notify(p_user, p_kind, p_detail, p_link); end if;
end $$;
revoke all on function public.notify_once(uuid, text, text, text, text) from public, anon, authenticated;

-- One trigger function for the things that happen in a table. A notice that can't be written never
-- stops the thing itself.
create or replace function public.notice_event() returns trigger
language plpgsql security definer set search_path = '' as $$
declare who uuid; title text; r record;
begin
  begin
    if tg_table_name = 'dream_reactions' then
      -- "Someone reacted": never who or which. One unread line per dream, however many reactions.
      select d.user_id, to_char(d.dream_date, 'FMDD Mon') into who, title from public.dreams d where d.id = new.dream_id;
      if who is not null and who <> new.user_id and not exists (
        select 1 from public.friend_blocks b where b.owner = who and b.blocked = new.user_id
      ) and not exists (
        select 1 from public.notifications n where n.user_id = who and n.kind = 'reaction'
          and (n.read_at is null or n.created_at > now() - interval '1 day')
          and n.link = '/dreams/' || new.dream_id || '/card'
      ) then
        perform public.notify(who, 'reaction', title, '/dreams/' || new.dream_id || '/card');
      end if;

    elsif tg_table_name = 'circle_shares' then
      select c.name into title from public.circles c where c.id = new.circle_id;
      for r in
        select m.user_id from public.circle_members m
        where m.circle_id = new.circle_id and m.user_id <> new.user_id
          and not exists (select 1 from public.friend_blocks b
            where (b.owner = m.user_id and b.blocked = new.user_id) or (b.owner = new.user_id and b.blocked = m.user_id))
          and not exists (select 1 from public.notifications n where n.user_id = m.user_id and n.kind = 'circle_share'
            and (n.read_at is null or n.created_at > now() - interval '3 hours') and n.link = '/circles/' || new.circle_id)
      loop
        perform public.notify(r.user_id, 'circle_share', title, '/circles/' || new.circle_id);
      end loop;

    elsif tg_table_name = 'partner_shares' then
      select case when p.a = new.user_id then p.b else p.a end into who
      from public.partnerships p where new.user_id in (p.a, p.b);
      if who is not null and not exists (
        select 1 from public.notifications n where n.user_id = who and n.kind = 'partner_share'
          and (n.read_at is null or n.created_at > now() - interval '3 hours')
      ) then
        perform public.notify(who, 'partner_share', null, '/partner');
      end if;

    elsif tg_table_name = 'user_achievements' then
      perform public.notify_once(new.user_id, 'award:' || new.code, 'award', new.code, '/dashboard?tab=progress');

    elsif tg_table_name = 'painting_weeks' then
      select o.user_id into who from public.painting_offers o where o.picture_id = new.picture_id;
      if who is not null then
        perform public.notify_once(who, 'painting:' || new.picture_id, 'painting_chosen', null, '/painting-of-the-week');
      end if;

    elsif tg_table_name = 'suggestions' then
      if new.status is distinct from old.status or (new.response is not null and new.response is distinct from old.response) then
        delete from public.notifications n where n.user_id = new.user_id and n.kind = 'reply' and n.link = '/suggestions' and n.read_at is null;
        perform public.notify(new.user_id, 'reply', 'suggestion', '/suggestions');
      end if;

    elsif tg_table_name = 'content_reports' then
      -- The reporter hears it was looked at, not what was decided. Child safety reports stay silent.
      if new.reporter_id is not null and old.status = 'new' and new.status <> 'new' and new.reason <> 'child_safety' then
        perform public.notify_once(new.reporter_id, 'report:' || new.id, 'reply', 'report', '/complaints');
      end if;

    elsif tg_table_name = 'member_bonus' then
      if new.bonus_until > now() and (tg_op = 'INSERT' or new.bonus_until > old.bonus_until + interval '1 day') then
        perform public.notify(new.user_id, 'membership',
          case when new.bonus_until < '2090-01-01' then 'added:' || to_char(new.bonus_until, 'FMDD Mon YYYY') else 'added' end, '/supporter');
      end if;

    elsif tg_table_name = 'admin_access_log' then
      if new.told then perform public.notify(new.subject_user, 'access', null, '/dream-privacy'); end if;
    end if;
  exception when others then
    raise warning 'notice_event on %: %', tg_table_name, sqlerrm;
  end;
  return null; -- after trigger
end $$;
revoke all on function public.notice_event() from public, anon, authenticated;

create or replace trigger notice_reaction after insert on public.dream_reactions for each row execute function public.notice_event();
create or replace trigger notice_circle_share after insert on public.circle_shares for each row execute function public.notice_event();
create or replace trigger notice_partner_share after insert on public.partner_shares for each row execute function public.notice_event();
create or replace trigger notice_award after insert on public.user_achievements for each row execute function public.notice_event();
create or replace trigger notice_painting after insert or update on public.painting_weeks for each row execute function public.notice_event();
create or replace trigger notice_suggestion after update on public.suggestions for each row execute function public.notice_event();
create or replace trigger notice_report after update on public.content_reports for each row execute function public.notice_event();
create or replace trigger notice_bonus after insert or update on public.member_bonus for each row execute function public.notice_event();
create or replace trigger notice_access after insert on public.admin_access_log for each row execute function public.notice_event();

-- The things that come round with time. Called by /api/reminders; each is said once.
create or replace function public.sweep_notices()
returns int language plpgsql security definer set search_path = '' as $$
declare
  r record;
  n int := 0;
  today date := (now() at time zone 'UTC')::date;
  last_month date := (date_trunc('month', now() at time zone 'UTC') - interval '1 month')::date;
begin
  for r in
    with due (user_id, key, kind, detail, link) as (
      -- Seven dreams in the last 90 days: the first dream profile is ready to make.
      select d.user_id, 'profile_ready', 'progress', 'profile_ready', '/dream-profile'
      from public.dreams d
      where d.dream_date > today - 90 and d.created_at < ((d.dream_date + 2)::timestamp at time zone 'UTC')
        and not exists (select 1 from public.dream_profiles p where p.user_id = d.user_id)
      group by d.user_id having count(distinct d.dream_date) >= 7
      union all
      -- A month and seven new dreams since the last one: worth a fresh look.
      select p.user_id, 'profile_refresh:' || p.last_id, 'progress', 'profile_refresh', '/dream-profile'
      from (select user_id, max(id) as last_id, max(created_at) as made from public.dream_profiles group by user_id) p
      where p.made < now() - interval '30 days'
        and (select count(*) from public.dreams d where d.user_id = p.user_id and d.created_at > p.made) >= 7
      union all
      -- The month just gone, for anyone who logged three nights of it.
      select x.user_id, 'month:' || to_char(last_month, 'YYYY-MM'), 'progress', 'month:' || to_char(last_month, 'FMMonth'), '/patterns?tab=changes'
      from (
        select d.user_id, d.dream_date as night from public.dreams d
        union select s.user_id, s.night from public.sleep_nights s
      ) x
      where extract(day from today) <= 7 and x.night >= last_month and x.night < last_month + interval '1 month'
      group by x.user_id having count(*) >= 3
      union all
      -- The year in dreams, from 27 December to 10 January.
      select d.user_id, 'year:' || to_char(today - 10, 'YYYY'), 'progress', 'year:' || to_char(today - 10, 'YYYY'), '/year'
      from public.dreams d
      where (to_char(today, 'MMDD') >= '1227' or to_char(today, 'MMDD') <= '0110')
        and to_char(d.dream_date, 'YYYY') = to_char(today - 10, 'YYYY')
      group by d.user_id having count(*) >= 5
      union all
      -- A picture test night entered but not ranked.
      select t.user_id, 'rank:' || t.id, 'progress', 'rank', '/picture-test/' || t.id
      from public.research_trials t
      where t.ranked_at is null and t.started_at < now() - interval '6 hours' and t.started_at > now() - interval '14 days'
      union all
      -- Seven nights logged: the free trial is there if wanted.
      select u.user_id, 'trial_ready', 'membership', 'trial_ready', '/dashboard'
      from public.profiles u
      where public.member_tier(u.user_id) is null
        and not exists (select 1 from public.member_trials t where t.user_id = u.user_id)
        and not exists (select 1 from public.memberships m where m.user_id = u.user_id)
        and public.nights_logged(u.user_id) >= 7
      union all
      -- Free time about to end, so it never just vanishes.
      select t.user_id, 'trial_ends', 'membership', 'ends:' || to_char(t.ends_at, 'FMDD Mon'), '/supporter'
      from public.member_trials t
      where t.ends_at between now() and now() + interval '3 days'
        and not exists (select 1 from public.memberships m where m.user_id = t.user_id and m.status in ('active', 'trialing', 'past_due'))
        and not exists (select 1 from public.member_bonus b where b.user_id = t.user_id and b.bonus_until > t.ends_at)
      union all
      select b.user_id, 'bonus_ends:' || to_char(b.bonus_until, 'YYYY-MM-DD'), 'membership', 'ends:' || to_char(b.bonus_until, 'FMDD Mon'), '/supporter'
      from public.member_bonus b
      where b.bonus_until between now() and now() + interval '7 days'
        and not exists (select 1 from public.memberships m where m.user_id = b.user_id and m.status in ('active', 'trialing', 'past_due'))
    )
    select * from due d
    where not exists (select 1 from public.notice_log l where l.user_id = d.user_id and l.key = d.key)
    limit 500
  loop
    perform public.notify_once(r.user_id, r.key, r.kind, r.detail, r.link);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.sweep_notices() from public, anon, authenticated;
grant execute on function public.sweep_notices() to service_role;

-- Site news (src/content/announcements.ts): one line to every account that exists when it goes out.
create or replace function public.announce(p_key text, p_title text, p_link text)
returns int language plpgsql security definer set search_path = '' as $$
declare n int := 0; r record;
begin
  insert into public.announcements (key) values (p_key) on conflict do nothing;
  if not found then return 0; end if;
  for r in select id from auth.users loop
    perform public.notify_once(r.id, 'news:' || p_key, 'news', p_title, p_link);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.announce(text, text, text) from public, anon, authenticated;
grant execute on function public.announce(text, text, text) to service_role;
