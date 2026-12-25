-- 0081: dream theme finder (free, no sign-up). Only counts are stored: a keyed hash of the
-- visitor's address and the day, never the dream. Written only by the server (service_role).
create table if not exists theme_finder_uses (
  who text not null,           -- HMAC of the IP address, or 'site' for the site-wide cap
  day date not null default current_date,
  n int not null default 0,
  primary key (who, day)
);
alter table theme_finder_uses enable row level security;
revoke all on theme_finder_uses from anon, authenticated;
grant select, insert, update, delete on theme_finder_uses to service_role;

-- Takes one use if both the visitor and the whole site are under their limits today.
-- Returns the visitor's uses left after this one, or -1 if refused.
create or replace function use_theme_finder(p_who text, p_limit int, p_site_limit int)
returns int language plpgsql security definer set search_path = public as $$
declare mine int; site int;
begin
  delete from theme_finder_uses where day < current_date - 2;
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
