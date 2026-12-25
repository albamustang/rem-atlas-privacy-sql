-- 0079: memberships bought through Google Play (the Android app), beside Stripe (his decision
-- 17 Nov 2026: Play Billing only in the app, 15%, same prices as the web).
-- Run once in the Supabase SQL editor. Safe to run twice.
--
-- One membership row per person, as before. `source` says where it was bought. A Play purchase is
-- tied to an account the first time the app sends us its purchase token; the server reads the
-- subscription from Google (never trusting the app) and writes this row with the secret key.
-- Nobody can write memberships from a browser (unchanged since 0014).

alter table public.memberships add column if not exists source text not null default 'stripe';
do $$ begin
  alter table public.memberships add constraint memberships_source_check check (source in ('stripe', 'play'));
exception when duplicate_object then null; end $$;
alter table public.memberships add column if not exists play_purchase_token text;
alter table public.memberships add column if not exists play_product_id text;
create unique index if not exists memberships_play_token_idx on public.memberships (play_purchase_token) where play_purchase_token is not null;

-- The server key writes these (auto-expose is off, so grants are explicit; see 0016).
grant select, insert, update on public.memberships to service_role;
