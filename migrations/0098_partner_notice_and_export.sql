-- 0098: dream partner leftovers (22 Dec 2026).
-- 1. The person who sent the invite hears when it's accepted. No name in the notice, only a link.
-- 2. my_partner_data(): your own pairing, open invite and shares, for "Download all your data".
--    Your side only: never your partner's id, name or dreams.

do $$
declare r record;
begin
  for r in
    select conrelid::regclass as tbl, conname from pg_constraint
    where contype = 'c' and conrelid in ('public.notifications'::regclass, 'public.profiles'::regclass)
      and pg_get_constraintdef(oid) like '%circle_invite%'
  loop
    execute format('alter table %s drop constraint %I', r.tbl, r.conname);
  end loop;
end $$;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('comment', 'bottle_reaction', 'friend_request', 'friend_accepted', 'circle_join', 'circle_invite', 'partner_accepted'));
alter table public.profiles add constraint profiles_push_kinds_check
  check (push_kinds <@ array['comment', 'bottle_reaction', 'friend_request', 'friend_accepted', 'circle_join', 'circle_invite', 'partner_accepted']);

create or replace function public.notify_partner_accepted() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.notify(new.a, 'partner_accepted', null, '/partner'); -- a = the inviter
  return new;
end $$;
revoke all on function public.notify_partner_accepted() from public, anon, authenticated;
create or replace trigger partnerships_notify after insert on public.partnerships
  for each row execute function public.notify_partner_accepted();

create or replace function public.my_partner_data()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when auth.uid() is null then null else jsonb_build_object(
    'paired_since', (select p.created_at from public.partnerships p where auth.uid() in (p.a, p.b)),
    'you_sent_the_invite', (select p.a = auth.uid() from public.partnerships p where auth.uid() in (p.a, p.b)),
    'open_invite', (select jsonb_build_object('code', i.code, 'created_at', i.created_at, 'expires_at', i.expires_at)
                    from public.partner_invites i where i.user_id = auth.uid()),
    'dreams_you_shared', coalesce((select jsonb_agg(jsonb_build_object('dream_id', s.dream_id, 'shared_at', s.shared_at) order by s.shared_at)
                                   from public.partner_shares s where s.user_id = auth.uid()), '[]'::jsonb)
  ) end;
$$;
revoke all on function public.my_partner_data() from public, anon;
grant execute on function public.my_partner_data() to authenticated;
