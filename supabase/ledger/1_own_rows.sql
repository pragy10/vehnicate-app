-- Lets people read only their OWN ledger entries (sent or received). Until
-- now anyone with the key inside the app could read everyone's.
-- Run the whole file in the Supabase SQL editor, on the TEST project first.
--
-- It changes no data and no rules about writing. The server's own key
-- (service_role) and functions that run as their owner still see everything.
-- Admins can read the full ledger in Supabase itself, not from an app.
--
-- Before saving, it reads the ledger as a signed-out visitor and as two real
-- people. If anything is off you get a red error and NOTHING is saved.
-- Safe to run twice. To remove it later, run 1_undo.sql.

drop table if exists pg_temp.ledger_privacy_result;
create temp table ledger_privacy_result (item text, value text);

begin;
set local lock_timeout = '5s';

do $$
declare
  rls_on boolean; forced boolean; names text; note text;
begin
  select relrowsecurity, relforcerowsecurity into rls_on, forced
  from pg_class where oid = 'public.ledger'::regclass;

  if forced then
    raise exception 'Nothing was changed: ledger also applies its rules to its owner. Send this to Claude.';
  end if;
  if not (select rolbypassrls from pg_roles where rolname = 'service_role') then
    raise exception 'Nothing was changed: the server key would lose access. Send this to Claude.';
  end if;

  -- Switching the rules on also stops writes that have no rule. Functions that
  -- write to the ledger with the caller's own rights would then fail.
  if not rls_on then
    select string_agg(p.oid::regprocedure::text, ', ') into names
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace and not p.prosecdef
      and p.prokind in ('f', 'p')
      and p.prosrc ~* '\m(insert\s+into|update|delete\s+from)\s+(only\s+)?("?public"?\.)?"?ledger\M';
    if names is not null then
      raise exception 'Nothing was changed: these functions may need changing first. Send this to Claude: %', names;
    end if;
  end if;

  -- Remembered for 1_undo.sql, also when this file is run twice.
  select obj_description(oid, 'pg_policy') into note
  from pg_policy where polrelid = 'public.ledger'::regclass and polname = 'ledger_only_own_rows';
  note := coalesce(note, case when rls_on then 'rules were on before' else 'rules were off before' end);

  insert into ledger_privacy_result values ('Row rules on ledger before', case when rls_on then 'on' else 'OFF' end);

  drop policy if exists ledger_only_own_rows on public.ledger;
  drop policy if exists ledger_read_own_rows on public.ledger;
  alter table public.ledger enable row level security;

  -- Allows reading your own entries...
  -- (both roles: signed-in requests may arrive as either one)
  create policy ledger_read_own_rows on public.ledger
    as permissive for select to anon, authenticated
    using ((select auth.jwt() ->> 'sub') in (sender_id, receiver_id));
  -- ...and nothing more, whatever other rules on this table allow.
  create policy ledger_only_own_rows on public.ledger
    as restrictive for select to anon, authenticated
    using ((select auth.jwt() ->> 'sub') in (sender_id, receiver_id));
  execute format('comment on policy ledger_only_own_rows on public.ledger is %L', note);
end $$;

-- Read it as the app and the website would.
do $$
declare
  r text; uid text; total bigint; expected bigint; seen bigint; foreign_rows bigint; tested int := 0;
begin
  select count(*) into total from public.ledger;
  if total = 0 then raise exception 'The ledger is empty, so this can''t be tested. Nothing was changed.'; end if;

  foreach r in array array['anon', 'authenticated'] loop
    -- Signed out.
    begin
      perform set_config('request.jwt.claims', '', true);
      execute format('set local role %I', r);
      select count(*) into seen from public.ledger;
      raise exception 'UNDO';
    exception when others then
      if sqlerrm <> 'UNDO' then raise; end if;
    end;
    if seen <> 0 then
      raise exception 'TEST FAILED: a signed-out visitor (%) still sees % entries', r, seen;
    end if;

    -- Signed in: exactly their own entries.
    for uid in
      select l.receiver_id::text from public.ledger l where l.receiver_id is not null
      group by l.receiver_id order by count(*) desc limit 2
    loop
      select count(*) into expected from public.ledger
        where receiver_id::text = uid or sender_id::text = uid;
      begin
        perform set_config('request.jwt.claims', jsonb_build_object('sub', uid)::text, true);
        execute format('set local role %I', r);
        select count(*),
               count(*) filter (where receiver_id::text is distinct from uid and sender_id::text is distinct from uid)
          into seen, foreign_rows from public.ledger;
        raise exception 'UNDO';
      exception when others then
        if sqlerrm <> 'UNDO' then raise; end if;
      end;
      if foreign_rows <> 0 then raise exception 'TEST FAILED: a person (%) sees entries of others', r; end if;
      if seen <> expected then
        raise exception 'TEST FAILED: a person (%) sees % of their % entries', r, seen, expected;
      end if;
      tested := tested + 1;
    end loop;
  end loop;

  if tested = 0 then raise exception 'No entry has a receiver, so this can''t be tested. Nothing was changed.'; end if;
  insert into ledger_privacy_result values
    ('Ledger privacy', 'on, all checks passed'),
    ('Entries in the ledger', total::text),
    ('A signed-out visitor sees', '0');
end $$;

-- Other ways to the same entries, and who may write. This only lists them.
insert into ledger_privacy_result
select 'LOOK AT: view that reads the ledger', c.oid::regclass::text
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where c.relkind in ('v', 'm') and n.nspname = 'public'
  and pg_get_viewdef(c.oid) ~* '\mledger\M'
  and (has_table_privilege('anon', c.oid, 'select') or has_table_privilege('authenticated', c.oid, 'select'));
insert into ledger_privacy_result
select 'LOOK AT: function people can call that reads the ledger', p.oid::regprocedure::text
from pg_proc p
where p.pronamespace = 'public'::regnamespace and p.prosecdef
  and p.prorettype <> 'trigger'::regtype
  and p.prosrc ~* '\m(from|join)\s+("?public"?\.)?"?ledger\M'
  and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
insert into ledger_privacy_result
select 'LOOK AT: rule that allows writing to the ledger', format('%s (%s, %s): %s', policyname, cmd, roles::text, coalesce(with_check, qual))
from pg_policies
where schemaname = 'public' and tablename = 'ledger' and cmd <> 'SELECT';

commit;
select * from ledger_privacy_result;
