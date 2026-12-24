-- core_roles_grants verify: read-only. The grants setup made are intact, and
-- they work when actually switching role (set local role is allowed in a
-- read-only transaction; privilege checks run before the read-only check).
begin transaction read only;

do $$
begin
  assert (select count(*) from ts_core_roles_grants.items) = 3, 'postgres sees 3 rows';

  -- schema usage
  assert has_schema_privilege('anon', 'ts_core_roles_grants', 'usage'), 'anon has schema usage';
  assert has_schema_privilege('authenticated', 'ts_core_roles_grants', 'usage'), 'authenticated has schema usage';
  assert has_schema_privilege('service_role', 'ts_core_roles_grants', 'usage'), 'service_role has schema usage';
  assert not has_schema_privilege('anon', 'ts_core_roles_grants', 'create'), 'anon has no schema create';

  -- anon: column-level select on id and pub only
  assert has_column_privilege('anon', 'ts_core_roles_grants.items', 'id', 'select'), 'anon can select id';
  assert has_column_privilege('anon', 'ts_core_roles_grants.items', 'pub', 'select'), 'anon can select pub';
  assert not has_column_privilege('anon', 'ts_core_roles_grants.items', 'secret', 'select'), 'anon must not select secret';
  assert not has_table_privilege('anon', 'ts_core_roles_grants.items', 'select'), 'anon has no table-wide select';
  assert not has_table_privilege('anon', 'ts_core_roles_grants.items', 'insert'), 'anon has no insert';

  -- authenticated: select/insert/update, no delete
  assert has_table_privilege('authenticated', 'ts_core_roles_grants.items', 'select'), 'authenticated can select';
  assert has_table_privilege('authenticated', 'ts_core_roles_grants.items', 'insert'), 'authenticated can insert';
  assert has_table_privilege('authenticated', 'ts_core_roles_grants.items', 'update'), 'authenticated can update';
  assert not has_table_privilege('authenticated', 'ts_core_roles_grants.items', 'delete'), 'authenticated must not delete';

  -- service_role: all
  assert has_table_privilege('service_role', 'ts_core_roles_grants.items', 'select'), 'service_role can select';
  assert has_table_privilege('service_role', 'ts_core_roles_grants.items', 'insert'), 'service_role can insert';
  assert has_table_privilege('service_role', 'ts_core_roles_grants.items', 'update'), 'service_role can update';
  assert has_table_privilege('service_role', 'ts_core_roles_grants.items', 'delete'), 'service_role can delete';

  -- function execute: authenticated only
  assert has_function_privilege('authenticated', 'ts_core_roles_grants.who()', 'execute'), 'authenticated can execute who()';
  assert not has_function_privilege('anon', 'ts_core_roles_grants.who()', 'execute'), 'anon must not execute who()';
end $$;

-- anon, for real
set local role anon;
do $$
declare
  n bigint;
begin
  assert current_user = 'anon', 'running as anon';
  select count(*) into n from ts_core_roles_grants.items;
  assert n = 3, format('anon counts %s rows, expected 3', n);
end $$;
do $$
declare
  p text[];
begin
  select array_agg(pub order by id) into p from ts_core_roles_grants.items;
  assert p = array['pub 1', 'pub 2', 'pub 3'], format('anon reads pub column: %s', p);
  begin
    perform secret from ts_core_roles_grants.items;
    raise exception 'anon must not read secret';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from ts_core_roles_grants.items;
    raise exception 'anon must not select *';
  exception when insufficient_privilege then null;
  end;
  begin
    perform ts_core_roles_grants.who();
    raise exception 'anon must not execute who()';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- authenticated
set local role authenticated;
do $$
begin
  assert (select secret from ts_core_roles_grants.items where id = 2) = 'secret 2', 'authenticated reads secret';
  assert ts_core_roles_grants.who() = 'authenticated', 'who() runs as authenticated';
end $$;
reset role;

-- service_role
set local role service_role;
do $$
begin
  assert (select count(*) from ts_core_roles_grants.items) = 3, 'service_role sees 3 rows';
end $$;
reset role;

commit;
