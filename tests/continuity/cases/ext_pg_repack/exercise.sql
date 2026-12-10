-- ext_pg_repack exercise: the SQL surface of pg_repack as postgres. The repack
-- itself is done by the client binary (and needs --no-superuser-check for a
-- non-superuser), so it is not covered here. This checks the extension's
-- catalog objects, the effects of the after-create script (postgres can use
-- the repack schema), and the helper functions the client calls, on a table of
-- its own. Stateless: runs in a transaction that is rolled back.
-- Install only when absent: with supautils, even `create extension if not
-- exists` on an installed extension re-runs the after-create script (grants),
-- and 3 concurrent copies fail with "tuple concurrently updated".
select not exists (select 1 from pg_extension where extname = 'pg_repack') as need_ext \gset
\if :need_ext
  create schema if not exists extensions;
  create extension if not exists pg_repack with schema extensions;
\endif

begin;
select 'tsx_ext_pg_repack_' || pg_backend_pid() as sch \gset
create schema :"sch";
create table :"sch".t (id int primary key, grp int not null, v text);
create index t_grp_idx on :"sch".t (grp, id);
select set_config('tsx.sch', :'sch', true);

do $$
declare
  s text := current_setting('tsx.sch');
  tbl regclass := (s || '.t')::regclass;
  got text;
begin
  -- extension objects
  assert (select count(*) from pg_extension where extname = 'pg_repack') = 1, 'pg_repack is installed';
  assert exists (select 1 from pg_namespace where nspname = 'repack'), 'schema repack exists (pg_repack is not relocatable)';
  assert repack.version() = repack.version_sql(), format('C and SQL versions agree: %s vs %s', repack.version(), repack.version_sql());
  assert repack.version() like 'pg_repack %', 'version string format, got ' || repack.version();
  assert (select count(*) from pg_proc where pronamespace = 'repack'::regnamespace
            and proname in ('repack_apply', 'repack_swap', 'repack_drop', 'repack_trigger', 'repack_index_swap',
                            'create_log_table', 'create_table', 'disable_autovacuum', 'get_order_by', 'get_assign')) >= 10,
         'core repack functions exist';
  assert exists (select 1 from pg_class where relnamespace = 'repack'::regnamespace and relname = 'tables' and relkind = 'v'), 'repack.tables view';
  assert exists (select 1 from pg_class where relnamespace = 'repack'::regnamespace and relname = 'primary_keys' and relkind = 'v'), 'repack.primary_keys view';

  -- after-create script: postgres can use and read the repack schema
  assert has_schema_privilege('postgres', 'repack', 'USAGE'), 'postgres has USAGE on schema repack';
  assert has_schema_privilege('postgres', 'repack', 'CREATE'), 'postgres has CREATE on schema repack (log/temp tables are created there)';
  assert has_table_privilege('postgres', 'repack.tables', 'SELECT'), 'postgres can select repack.tables';
  assert has_table_privilege('postgres', 'repack.primary_keys', 'SELECT'), 'postgres can select repack.primary_keys';
  assert exists (
    select 1 from pg_default_acl d, aclexplode(d.defaclacl) a
     where d.defaclnamespace = 'repack'::regnamespace and d.defaclobjtype = 'r'
       and a.grantee = 'postgres'::regrole and a.privilege_type = 'INSERT'),
    'default privileges on tables in schema repack grant postgres access';

  -- repack.tables describes our new table (the client reads this view)
  assert (select count(*) from repack.tables where relid = tbl) = 1, 'repack.tables lists a table with a primary key';
  assert (select count(*) from repack.primary_keys where indrelid = tbl) = 1, 'repack.primary_keys lists its pkey';

  -- deterministic helpers
  assert repack.oid2text(tbl) = s || '.t', 'oid2text, got ' || repack.oid2text(tbl);
  assert repack.get_columns_for_create_as(tbl) = 'id,grp,v', 'get_columns_for_create_as, got ' || repack.get_columns_for_create_as(tbl);
  got := repack.get_assign(tbl, 'x');
  assert got = '(id, grp, v) = (x.id, x.grp, x.v)', 'get_assign, got ' || got;
  got := repack.get_order_by((s || '.t_grp_idx')::regclass, tbl);
  assert got = 'grp, id', 'get_order_by for the secondary index, got ' || got;
  assert repack.get_table_and_inheritors(tbl)::text = '{' || tbl::oid || '}', 'get_table_and_inheritors of a plain table';
end $$;
rollback;
