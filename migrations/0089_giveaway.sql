-- 0089: winter giveaway, 21 Dec 2026 to 19 Jan 2027 (his decisions, 15 Dec; terms at /giveaway).
-- Prizes are six months of Member or Patron, added as bonus time (no Stripe, nothing renews).
-- (1) member_bonus gains a tier, so bonus time can be Patron; member_tier() returns it.
-- (2) giveaway_codes: one-time codes made by an admin for each winner. Claimed by the winner
--     (18+ tick) within 14 days. A winner who already pays chooses: the six months start when
--     their paid period ends, or the code is turned into a gift code for someone else.
-- (3) giveaway_site_entrants(week): admins only, people who logged 3+ nights that week (UK time).

alter table public.member_bonus add column if not exists tier text not null default 'member';
alter table public.member_bonus drop constraint if exists member_bonus_tier_check;
alter table public.member_bonus add constraint member_bonus_tier_check check (tier in ('member', 'patron'));

create or replace function public.member_tier(uid uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select tier from public.memberships
     where user_id = uid and status in ('active', 'trialing', 'past_due')),
    (select tier from public.member_bonus
     where user_id = uid and now() < bonus_until and tier = 'patron'),
    (select 'member' from public.member_trials
     where user_id = uid and now() < ends_at),
    (select 'member' from public.member_bonus
     where user_id = uid and now() < bonus_until)
  );
$$;
grant execute on function public.member_tier(uuid) to anon, authenticated;

create table if not exists public.giveaway_codes (
  code text primary key,
  week smallint not null check (week between 1 and 4),
  tier text not null check (tier in ('member', 'patron')),
  winner text not null check (length(winner) between 1 and 120), -- handle or username, for the admin list
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days',
  claimed_by uuid references auth.users(id) on delete set null,
  claimed_at timestamptz,
  how text check (how in ('now', 'after_plan', 'gifted')),
  gift_code text unique, -- set when the winner turned it into a gift
  gift_of text references public.giveaway_codes(code) -- on a gift code: the code it came from
);
alter table public.giveaway_codes enable row level security; -- no policies: functions only

-- A random 10-character code, no look-alike letters.
create or replace function public.giveaway_new_code()
returns text language plpgsql set search_path = '' as $$
declare c text := ''; a text := 'abcdefghjkmnpqrstuvwxyz23456789';
begin
  for i in 1..10 loop
    c := c || substr(a, 1 + (get_byte(extensions.gen_random_bytes(1), 0) % length(a)), 1);
  end loop;
  return c;
end;
$$;

-- Admin: make one code for one winner.
create or replace function public.create_giveaway_code(p_week int, p_tier text, p_winner text)
returns text language plpgsql security definer set search_path = '' as $$
declare c text;
begin
  if not public.is_site_admin() then raise exception 'Not allowed.' using errcode = '42501'; end if;
  loop
    c := public.giveaway_new_code();
    exit when not exists (select 1 from public.giveaway_codes where code = c);
  end loop;
  insert into public.giveaway_codes (code, week, tier, winner) values (c, p_week, p_tier, trim(p_winner));
  return c;
end;
$$;

-- Admin: every code and what happened to it.
create or replace function public.admin_giveaway_codes()
returns table (code text, week smallint, tier text, winner text, created_at timestamptz, expires_at timestamptz,
  claimed_at timestamptz, how text, gift_of text)
language sql stable security definer set search_path = '' as $$
  select g.code, g.week, g.tier, g.winner, g.created_at, g.expires_at, g.claimed_at, g.how, g.gift_of
  from public.giveaway_codes g where public.is_site_admin() order by g.week, g.created_at;
$$;

-- Anyone signed in: what a code is, before claiming it. Says nothing about who won.
create or replace function public.giveaway_code_info(p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when g.code is null then null else jsonb_build_object(
    'tier', g.tier, 'week', g.week,
    'state', case when g.claimed_at is not null then 'claimed' when now() > g.expires_at then 'expired' else 'open' end,
    'gift', g.gift_of is not null,
    'paying', exists (select 1 from public.memberships m where m.user_id = auth.uid()
                      and m.status in ('active', 'trialing', 'past_due')))
  end
  from (select 1) x left join public.giveaway_codes g on g.code = lower(trim(p_code))
  where auth.uid() is not null;
$$;

-- Claim a code. p_how: 'now' (or after the paid period, for paying members) or 'gift'.
-- Returns the gift code when gifting, else null.
create or replace function public.claim_giveaway_code(p_code text, p_over_18 boolean, p_how text default 'now')
returns text language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  g public.giveaway_codes;
  paid_end timestamptz;
  start_at timestamptz;
  gift text;
begin
  if uid is null then raise exception 'log in first' using errcode = '42501'; end if;
  if p_over_18 is not true then raise exception 'prizes are 18+' using errcode = 'P0001'; end if;
  select * into g from public.giveaway_codes where code = lower(trim(p_code)) for update;
  if g.code is null then raise exception 'no such code' using errcode = 'P0002'; end if;
  if g.claimed_at is not null then raise exception 'already claimed' using errcode = 'P0003'; end if;
  if now() > g.expires_at then raise exception 'expired' using errcode = 'P0004'; end if;

  select case when m.status in ('active', 'trialing', 'past_due') then greatest(now(), coalesce(m.current_period_end, now())) end
    into paid_end from public.memberships m where m.user_id = uid;

  if p_how = 'gift' then
    -- Only a winner who already pays can gift, and a gift can't be gifted again.
    if paid_end is null or g.gift_of is not null then raise exception 'gift not allowed' using errcode = 'P0005'; end if;
    loop
      gift := public.giveaway_new_code();
      exit when not exists (select 1 from public.giveaway_codes where code = gift);
    end loop;
    insert into public.giveaway_codes (code, week, tier, winner, expires_at, gift_of)
      values (gift, g.week, g.tier, 'gift from ' || g.winner, now() + interval '30 days', g.code);
    update public.giveaway_codes set claimed_by = uid, claimed_at = now(), how = 'gifted', gift_code = gift where code = g.code;
    return gift;
  end if;

  -- Six months from now, from the end of their paid period, or added to bonus time already running.
  start_at := greatest(now(), coalesce(paid_end, now()),
    coalesce((select b.bonus_until from public.member_bonus b where b.user_id = uid and b.bonus_until > now()), now()));
  insert into public.member_bonus (user_id, bonus_until, tier) values (uid, start_at + interval '6 months', g.tier)
  on conflict (user_id) do update set
    bonus_until = excluded.bonus_until,
    tier = case when public.member_bonus.tier = 'patron' or excluded.tier = 'patron' then 'patron' else 'member' end;
  update public.giveaway_codes set claimed_by = uid, claimed_at = now(),
    how = case when paid_end is not null then 'after_plan' else 'now' end where code = g.code;
  return null;
end;
$$;

-- Admin: people who logged at least 3 nights during a giveaway week (Monday to Sunday, UK time),
-- counting dreams and "no dream recalled" nights by when they were saved.
create or replace function public.giveaway_site_entrants(p_from date, p_to date)
returns table (user_id uuid, username text, nights bigint)
language sql stable security definer set search_path = '' as $$
  with logged as (
    select d.user_id, d.dream_date as night from public.dreams d
    where (d.created_at at time zone 'Europe/London')::date between p_from and p_to
    union
    select n.user_id, n.night from public.sleep_nights n
    where n.no_recall and (n.created_at at time zone 'Europe/London')::date between p_from and p_to
  )
  select l.user_id, p.username, count(distinct l.night)
  from logged l left join public.profiles p on p.user_id = l.user_id
  where public.is_site_admin()
    and not exists (select 1 from public.site_admins a where a.user_id = l.user_id)
  group by l.user_id, p.username
  having count(distinct l.night) >= 3;
$$;

revoke all on function public.giveaway_new_code() from public, anon, authenticated;
revoke all on function public.create_giveaway_code(int, text, text), public.admin_giveaway_codes(),
  public.giveaway_code_info(text), public.claim_giveaway_code(text, boolean, text),
  public.giveaway_site_entrants(date, date) from public, anon;
grant execute on function public.create_giveaway_code(int, text, text), public.admin_giveaway_codes(),
  public.giveaway_code_info(text), public.claim_giveaway_code(text, boolean, text),
  public.giveaway_site_entrants(date, date) to authenticated;
