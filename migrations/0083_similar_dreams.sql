-- REM Atlas: similar dreams by meaning (members; docs/member-ai-tools-plan.md, tool 5).
-- Each dream's text is turned into a list of numbers by OpenAI (an "embedding"); dreams whose
-- numbers are close are about similar things. Owner only, never public. Explicit dreams and
-- people with AI analysis switched off have none. Run once in the Supabase SQL editor.

create extension if not exists vector with schema extensions;

create table if not exists public.dream_embeddings (
  dream_id uuid primary key references public.dreams(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  text_hash text not null,                 -- which version of the words this was made from
  embedding extensions.vector(512) not null,
  created_at timestamptz not null default now()
);
create index if not exists dream_embeddings_user_idx on public.dream_embeddings(user_id);

alter table public.dream_embeddings enable row level security;
drop policy if exists "owner reads own embeddings" on public.dream_embeddings;
create policy "owner reads own embeddings" on public.dream_embeddings for select using (auth.uid() = user_id);
drop policy if exists "owner writes own embeddings" on public.dream_embeddings;
create policy "owner writes own embeddings" on public.dream_embeddings for insert
  with check (auth.uid() = user_id and exists (select 1 from public.dreams d where d.id = dream_id and d.user_id = auth.uid() and not d.is_explicit));
drop policy if exists "owner updates own embeddings" on public.dream_embeddings;
create policy "owner updates own embeddings" on public.dream_embeddings for update
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "owner deletes own embeddings" on public.dream_embeddings;
create policy "owner deletes own embeddings" on public.dream_embeddings for delete using (auth.uid() = user_id);
revoke all on public.dream_embeddings from anon;
grant select, insert, update, delete on public.dream_embeddings to authenticated;

-- The person's own dreams closest in meaning to one of theirs (Row Level Security keeps it to their own).
create or replace function public.similar_dreams(p_dream uuid, p_limit int default 5)
returns table (dream_id uuid, similarity double precision)
language sql
stable
security invoker
set search_path = ''
as $$
  select e.dream_id, 1 - (e.embedding operator(extensions.<=>) t.embedding)
  from public.dream_embeddings e
  join public.dream_embeddings t on t.dream_id = p_dream and t.user_id = e.user_id
  where e.dream_id <> p_dream and e.user_id = auth.uid()
  order by e.embedding operator(extensions.<=>) t.embedding
  limit least(greatest(p_limit, 1), 10);
$$;
revoke all on function public.similar_dreams(uuid, int) from public, anon;
grant execute on function public.similar_dreams(uuid, int) to authenticated;

-- A dream that becomes explicit loses its embedding.
create or replace function public.dream_embeddings_explicit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_explicit and not coalesce(old.is_explicit, false) then
    delete from public.dream_embeddings where dream_id = new.id;
  end if;
  return new;
end;
$$;
revoke all on function public.dream_embeddings_explicit() from public, anon, authenticated;
drop trigger if exists dream_embeddings_explicit on public.dreams;
create trigger dream_embeddings_explicit after update of is_explicit on public.dreams
  for each row execute function public.dream_embeddings_explicit();

-- Switching AI analysis off deletes them all.
create or replace function public.dream_embeddings_ai_off()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not new.ai_analysis and coalesce(old.ai_analysis, true) then
    delete from public.dream_embeddings where user_id = new.user_id;
  end if;
  return new;
end;
$$;
revoke all on function public.dream_embeddings_ai_off() from public, anon, authenticated;
drop trigger if exists dream_embeddings_ai_off on public.profiles;
create trigger dream_embeddings_ai_off after update of ai_analysis on public.profiles
  for each row execute function public.dream_embeddings_ai_off();
