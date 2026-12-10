-- core_rls verify: read-only; fails unless populate's rows, setup's policies
-- and the per-role row visibility are intact. Expected answers are literals.
-- `set local role` is allowed in a read-only transaction and on a hot standby.
-- Robustness note: postgres sees everything because it OWNS the table (owners
-- bypass RLS unless FORCE is set); this does not depend on superuser.
begin transaction read only;

-- definitions: RLS flags, policies, grants
do $$
declare
  n bigint;
begin
  assert (select relrowsecurity from pg_class where oid = 'ts_core_rls.notes'::regclass),
         'row level security is enabled';
  assert not (select relforcerowsecurity from pg_class where oid = 'ts_core_rls.notes'::regclass),
         'row level security is not forced';
  select count(*) into n from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes';
  assert n = 4, format('expected 4 policies, found %s', n);
  assert (select cmd from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_select') = 'SELECT', 'select policy cmd';
  assert (select cmd from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_insert') = 'INSERT', 'insert policy cmd';
  assert (select cmd from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_update') = 'UPDATE', 'update policy cmd';
  assert (select cmd from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_delete') = 'DELETE', 'delete policy cmd';
  select count(*) into n from pg_policies
   where schemaname = 'ts_core_rls' and tablename = 'notes'
     and roles = '{authenticated}' and permissive = 'PERMISSIVE';
  assert n = 4, format('all 4 policies are permissive and for authenticated only; found %s', n);
  assert (select qual is not null and with_check is null from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_select'),
         'select policy has USING only';
  assert (select qual is null and with_check is not null from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_insert'),
         'insert policy has WITH CHECK only';
  assert (select qual is not null and with_check is not null from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_update'),
         'update policy has USING and WITH CHECK';
  assert (select qual is not null and with_check is null from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_delete'),
         'delete policy has USING only';
  assert (select count(*) from pg_policies where schemaname = 'ts_core_rls' and tablename = 'notes' and policyname = 'notes_select' and qual like '%request.jwt.claims%') = 1,
         'policy reads the request.jwt.claims setting';
  assert has_table_privilege('anon', 'ts_core_rls.notes', 'select'), 'anon has select grant';
  assert has_table_privilege('authenticated', 'ts_core_rls.notes', 'insert'), 'authenticated has insert grant';
  assert has_table_privilege('authenticated', 'ts_core_rls.notes', 'update'), 'authenticated has update grant';
  assert has_table_privilege('authenticated', 'ts_core_rls.notes', 'delete'), 'authenticated has delete grant';
  assert has_schema_privilege('anon', 'ts_core_rls', 'usage'), 'anon has schema usage';
  assert has_schema_privilege('authenticated', 'ts_core_rls', 'usage'), 'authenticated has schema usage';
end $$;

-- postgres (table owner) sees all rows
do $$
begin
  assert (select count(*) from ts_core_rls.notes) = 12, 'owner postgres sees all 12 rows';
  assert (select count(distinct owner) from ts_core_rls.notes) = 3, 'three distinct owners';
  assert (select owner from ts_core_rls.notes where id = 5) = 'aaaaaaaa-0000-0000-0000-000000000002', 'owner of note 5';
  assert (select body from ts_core_rls.notes where id = 12) = 'note 12', 'body of note 12';
end $$;

-- anon: grants but no policy, so zero rows
set local role anon;
do $$
declare
  n bigint;
begin
  assert current_user = 'anon', 'running as anon';
  select count(*) into n from ts_core_rls.notes;
  assert n = 0, format('anon should see 0 rows, saw %s', n);
end $$;
reset role;

-- authenticated with owner 1's sub
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"aaaaaaaa-0000-0000-0000-000000000001"}';
do $$
declare
  ids int[];
begin
  assert current_user = 'authenticated', 'running as authenticated';
  select array_agg(id order by id) into ids from ts_core_rls.notes;
  assert ids = '{1,4,7,10}', format('owner 1 should see notes 1,4,7,10; saw %s', ids);
  assert (select count(*) from ts_core_rls.notes where owner <> 'aaaaaaaa-0000-0000-0000-000000000001') = 0,
         'no foreign rows are visible';
end $$;
reset role;

-- owner 3
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"aaaaaaaa-0000-0000-0000-000000000003"}';
do $$
declare
  ids int[];
begin
  select array_agg(id order by id) into ids from ts_core_rls.notes;
  assert ids = '{3,6,9,12}', format('owner 3 should see notes 3,6,9,12; saw %s', ids);
end $$;
reset role;

-- a sub that owns nothing, and a token with no sub
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"aaaaaaaa-0000-0000-0000-0000000000ff"}';
do $$
declare
  n bigint;
begin
  select count(*) into n from ts_core_rls.notes;
  assert n = 0, format('unknown sub should see 0 rows, saw %s', n);
end $$;
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated"}';
do $$
declare
  n bigint;
begin
  select count(*) into n from ts_core_rls.notes;
  assert n = 0, format('claims without a sub should see 0 rows, saw %s', n);
end $$;
reset role;

-- back to the owner: everything again
do $$
begin
  assert current_user = 'postgres', 'back to postgres';
  assert (select count(*) from ts_core_rls.notes) = 12, 'postgres still sees all rows';
end $$;

commit;
