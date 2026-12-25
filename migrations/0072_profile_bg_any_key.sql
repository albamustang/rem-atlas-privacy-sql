-- REM Atlas: profile backgrounds grew from 6 to 24 (21 Nov 2026, his ask). The list of allowed
-- pictures now lives in src/lib/profile-appearance.ts (the server only saves keys from it), so the
-- database checks the shape of a key rather than a fixed list, and adding a picture needs no migration.
alter table profiles drop constraint if exists profiles_profile_bg_check;
alter table profiles add constraint profiles_profile_bg_check check (profile_bg ~ '^[a-z0-9-]{2,24}$');
