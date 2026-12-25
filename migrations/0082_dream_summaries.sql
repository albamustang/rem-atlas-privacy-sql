-- REM Atlas: one-line summaries of long dreams (members; docs/member-ai-tools-plan.md, tool 7).
-- Written by the same AI call as keywords and titles. Private like titles: the public views list
-- their columns by name, so this never appears publicly. Cleared whenever the dream's words
-- change, so a summary never describes old text. Run once in the Supabase SQL editor.

alter table dreams add column if not exists summary text;

alter table dreams drop constraint if exists dreams_summary_length;
alter table dreams add constraint dreams_summary_length check (summary is null or char_length(summary) between 1 and 240);

create or replace function public.dreams_summary_clear()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.description is distinct from old.description and new.summary is not distinct from old.summary then
    new.summary := null;
  end if;
  return new;
end;
$$;

drop trigger if exists dreams_summary_clear on dreams;
create trigger dreams_summary_clear before update on dreams
  for each row execute function public.dreams_summary_clear();
