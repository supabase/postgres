-- core_roles_grants exercise: the Supabase role contract, as postgres sees it,
-- plus the default privileges a new object gets. Platform state, not setup state,
-- so it lives here (point-in-time). Runs in a transaction that is rolled back;
-- objects carry the backend pid so copies can run concurrently.
begin;

-- the API roles exist with the shape clients depend on
do $$
begin
  assert (select count(*) from pg_roles where rolname in ('anon', 'authenticated', 'service_role', 'authenticator')) = 4,
         'anon, authenticated, service_role and authenticator must exist';
  assert not exists (select 1 from pg_roles where rolname in ('anon', 'authenticated', 'service_role', 'authenticator') and rolsuper),
         'API roles are not superusers';
  assert not exists (select 1 from pg_roles where rolname in ('anon', 'authenticated') and (rolbypassrls or rolcanlogin)),
         'anon/authenticated neither bypass RLS nor log in';
  assert (select rolbypassrls and not rolcanlogin from pg_roles where rolname = 'service_role'), 'service_role bypasses RLS, no login';
  assert (select rolcanlogin and not rolinherit and not rolbypassrls from pg_roles where rolname = 'authenticator'),
         'authenticator logs in, does not inherit, does not bypass RLS';

  -- authenticator can switch into the API roles (member without inherit), and postgres can switch into anon, authenticated and service_role
  assert pg_has_role('authenticator', 'anon', 'member'), 'authenticator is a member of anon';
  assert pg_has_role('authenticator', 'authenticated', 'member'), 'authenticator is a member of authenticated';
  assert pg_has_role('authenticator', 'service_role', 'member'), 'authenticator is a member of service_role';
  assert not pg_has_role('authenticator', 'anon', 'usage'), 'authenticator does not inherit anon privileges';
  assert pg_has_role('postgres', 'anon', 'usage') and pg_has_role('postgres', 'authenticated', 'usage')
         and pg_has_role('postgres', 'service_role', 'usage'),
         'postgres is a member of anon, authenticated and service_role';
  -- not asserted: postgres in authenticator (member on the 17 image, not on the 15 image)
end $$;

-- postgres can actually switch roles
set local role anon;
do $$ begin assert current_user = 'anon', 'set role anon'; end $$;
reset role;
set local role authenticated;
do $$ begin assert current_user = 'authenticated', 'set role authenticated'; end $$;
reset role;
set local role service_role;
do $$ begin assert current_user = 'service_role', 'set role service_role'; end $$;
reset role;

-- schemas: API roles can use public and extensions, but not create in public
do $$
begin
  assert has_schema_privilege('anon', 'public', 'usage') and has_schema_privilege('authenticated', 'public', 'usage')
         and has_schema_privilege('service_role', 'public', 'usage'), 'API roles have usage on public';
  assert has_schema_privilege('anon', 'extensions', 'usage') and has_schema_privilege('authenticated', 'extensions', 'usage')
         and has_schema_privilege('service_role', 'extensions', 'usage'), 'API roles have usage on extensions';
  assert not has_schema_privilege('anon', 'public', 'create') and not has_schema_privilege('authenticated', 'public', 'create'),
         'anon/authenticated cannot create in public';
  assert has_schema_privilege('postgres', 'public', 'create') and has_schema_privilege('postgres', 'extensions', 'create'),
         'postgres can create in public and extensions';
end $$;

-- default privileges: what postgres creates in public is usable by the API roles
do $$
declare
  t text := 'tsx_core_roles_grants_' || pg_backend_pid();
  r text;
  p text;
begin
  execute format('create table public.%I (a int, b int, c int)', t);
  execute format('create sequence public.%I', t || '_seq');
  execute format('create function public.%I() returns int language sql as ''select 1''', t || '_fn');
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    foreach p in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
      assert has_table_privilege(r, format('public.%I', t), p), format('%s should have %s on a new public table', r, p);
    end loop;
    foreach p in array array['usage', 'select', 'update'] loop
      assert has_sequence_privilege(r, format('public.%I', t || '_seq'), p), format('%s should have %s on a new public sequence', r, p);
    end loop;
    assert has_function_privilege(r, format('public.%I()', t || '_fn'), 'execute'), format('%s should execute a new public function', r);
  end loop;

  -- column-level grants: revoke the table grant, grant a column, and role anon sees exactly that column
  execute format('revoke all on public.%I from anon', t);
  execute format('grant select (a) on public.%I to anon', t);
  assert has_column_privilege('anon', format('public.%I', t), 'a', 'select'), 'anon column grant on a';
  assert not has_column_privilege('anon', format('public.%I', t), 'b', 'select'), 'no column grant on b';
  execute format('insert into public.%I values (1, 2, 3)', t);
  set local role anon;
  execute format('select a from public.%I', t);
  begin
    execute format('select b from public.%I', t);
    raise exception 'anon must not read column b';
  exception when insufficient_privilege then null;
  end;
  reset role;
end $$;

-- a table in a custom schema gets no default grants for the API roles
do $$
declare s text := 'tsx_core_roles_grants_' || pg_backend_pid() || '_s';
begin
  execute format('create schema %I', s);
  execute format('create table %I.t (a int)', s);
  assert not has_table_privilege('anon', format('%I.t', s), 'select'), 'no default grants outside public/storage';
end $$;
rollback;
