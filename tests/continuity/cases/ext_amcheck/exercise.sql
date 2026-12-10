-- ext_amcheck exercise: placement, privileges, and checks on a run-scoped
-- table. Per nix/tests/sql/amcheck.sql the extension lives in pg_catalog
-- (supautils pin), never public, because amcheck does no permission checks
-- of its own and public would be granted to the API roles by default
-- privileges. The extension is created only when absent: supautils re-runs
-- the after-create script on `create extension if not exists`, which fails
-- with "tuple concurrently updated" when copies run concurrently.
select not exists (select 1 from pg_extension where extname = 'amcheck') as need_create \gset
\if :need_create
create extension if not exists amcheck;
\endif

do $$
declare
  r record;
  n int := 0;
begin
  assert (select extnamespace::regnamespace::text from pg_extension where extname = 'amcheck') = 'pg_catalog',
    'amcheck is installed in pg_catalog, got '
    || (select extnamespace::regnamespace::text from pg_extension where extname = 'amcheck');
  -- every function the extension owns: postgres may execute; API roles may not
  for r in select p.oid::regprocedure as sig
             from pg_depend d join pg_proc p on p.oid = d.objid and d.classid = 'pg_proc'::regclass
             join pg_extension e on e.oid = d.refobjid
            where e.extname = 'amcheck' and d.deptype = 'e'
  loop
    n := n + 1;
    assert has_function_privilege('postgres', r.sig, 'execute'), 'postgres can execute ' || r.sig;
    assert not has_function_privilege('anon', r.sig, 'execute'), 'anon must not execute ' || r.sig;
    assert not has_function_privilege('authenticated', r.sig, 'execute'), 'authenticated must not execute ' || r.sig;
    assert not has_function_privilege('service_role', r.sig, 'execute'), 'service_role must not execute ' || r.sig;
  end loop;
  assert n >= 3, 'amcheck exposes at least bt_index_check, bt_index_parent_check, verify_heapam, got ' || n;
end $$;

-- run-scoped checks, all rolled back
begin;
select format('create table tsx_ext_amcheck_%s (id int primary key, v text)', pg_backend_pid()) \gexec
select format('create index tsx_ext_amcheck_%s_v on tsx_ext_amcheck_%s (v)', pg_backend_pid(), pg_backend_pid()) \gexec
select format('create index tsx_ext_amcheck_%s_h on tsx_ext_amcheck_%s using hash (id)', pg_backend_pid(), pg_backend_pid()) \gexec
select format('insert into tsx_ext_amcheck_%s select i, md5(i::text) from generate_series(1, 500) i', pg_backend_pid()) \gexec

do $$
declare
  t text := 'tsx_ext_amcheck_' || pg_backend_pid();
begin
  perform bt_index_check((t || '_pkey')::regclass);
  perform bt_index_check((t || '_v')::regclass, true);
  perform bt_index_parent_check((t || '_v')::regclass, true, true);
  assert (select count(*) from verify_heapam(t::regclass)) = 0, 'verify_heapam clean on a fresh table';

  -- checks reject what they cannot check, with the documented error codes
  begin
    perform bt_index_check((t || '_h')::regclass);
    raise exception 'bt_index_check must reject a hash index';
  exception when feature_not_supported then null;
  end;
  begin
    perform verify_heapam((t || '_v')::regclass);
    raise exception 'verify_heapam must reject an index';
  exception when wrong_object_type then null;
  end;
end $$;
rollback;
