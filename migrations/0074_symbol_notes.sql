-- REM Atlas: symbol notebook (tools plan, batch 6). Run once in the Supabase SQL editor.
-- Safe to run twice.
--
-- symbol_notes: what a recurring theme means TO YOU, in your own words. We never supply a
-- meaning. One note per theme. Owner only: never public, never on the map, never sent to AI.
-- Anyone can keep 5 notes; members keep up to 200. Someone whose membership lapses keeps every
-- note they wrote and can still edit and delete them; they just can't add more past 5.

create table if not exists symbol_notes (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  symbol text not null check (char_length(symbol) between 1 and 40 and symbol = lower(btrim(symbol))),
  note text not null check (char_length(note) between 1 and 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, symbol)
);

create or replace function symbol_notes_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  have int;
  allowed int;
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
    new.updated_at := now();
    select count(*) into have from symbol_notes where user_id = new.user_id;
    allowed := case when public.member_tier(new.user_id) is null then 5 else 200 end;
    if have >= allowed then
      raise exception 'symbol notebook full' using errcode = 'P0001',
        hint = case when allowed = 5 then 'members' else 'limit' end;
    end if;
  else
    new.user_id := old.user_id;
    new.symbol := old.symbol;
    new.created_at := old.created_at;
    new.updated_at := now();
  end if;
  return new;
end $$;

drop trigger if exists symbol_notes_guard on symbol_notes;
create trigger symbol_notes_guard before insert or update on symbol_notes
  for each row execute function symbol_notes_guard();

alter table symbol_notes enable row level security;
drop policy if exists "owner reads own symbol notes" on symbol_notes;
drop policy if exists "owner writes own symbol notes" on symbol_notes;
drop policy if exists "owner edits own symbol notes" on symbol_notes;
drop policy if exists "owner deletes own symbol notes" on symbol_notes;
create policy "owner reads own symbol notes" on symbol_notes for select using (auth.uid() = user_id);
create policy "owner writes own symbol notes" on symbol_notes for insert with check (auth.uid() = user_id);
create policy "owner edits own symbol notes" on symbol_notes for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "owner deletes own symbol notes" on symbol_notes for delete using (auth.uid() = user_id);
grant select, insert, update, delete on symbol_notes to authenticated;
revoke execute on function symbol_notes_guard() from public, anon, authenticated;
