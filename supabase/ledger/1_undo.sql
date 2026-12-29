-- Removes what 1_own_rows.sql added. If the ledger was open to everyone
-- before, it is open to everyone again.

begin;
do $$
declare note text;
begin
  select obj_description(oid, 'pg_policy') into note
  from pg_policy where polrelid = 'public.ledger'::regclass and polname = 'ledger_only_own_rows';
  if note is null then raise exception 'Nothing to undo: 1_own_rows.sql is not active.'; end if;

  drop policy ledger_only_own_rows on public.ledger;
  drop policy if exists ledger_read_own_rows on public.ledger;
  if note = 'rules were off before' then
    alter table public.ledger disable row level security;
  end if;
end $$;
commit;
