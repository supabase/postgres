-- ext_postgres_fdw verify: catalog state (server, options, mapping, foreign
-- table, FDW grants) and reads through the loopback connection. Needs the
-- stored server address to still reach this server; if the host address
-- changed, re-run setup with CONTINUITY_LOOPBACK_HOST set.
-- Guard: loopback needs a password (non-superuser); without PGPASSWORD, report n/a.
\getenv lb_pw PGPASSWORD
\if :{?lb_pw} \else \set lb_pw '' \endif
select (:'lb_pw' = '') as lb_nopw,
       to_regnamespace('ts_ext_postgres_fdw') is not null as lb_present \gset
\if :lb_nopw
  \if :lb_present
    do $$ begin raise exception 'continuity: ext_postgres_fdw: case objects exist but PGPASSWORD is not set (loopback needs it)'; end $$;
  \endif
  \echo continuity: ext_postgres_fdw not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
begin transaction read only;
set local search_path = ts_ext_postgres_fdw, extensions, public;
do $$
declare
  r record;
  tot numeric;
begin
  -- catalog state
  assert (select fdwname from pg_foreign_server s join pg_foreign_data_wrapper w on w.oid = s.srvfdw
           where srvname = 'ts_ext_postgres_fdw_srv') = 'postgres_fdw', 'server uses the postgres_fdw wrapper';
  assert (select srvoptions @> array['fetch_size=50', 'use_remote_estimate=false']
            from pg_foreign_server where srvname = 'ts_ext_postgres_fdw_srv'),
    'server options fetch_size/use_remote_estimate preserved, got ' || (select srvoptions::text from pg_foreign_server where srvname = 'ts_ext_postgres_fdw_srv');
  assert (select srvowner::regrole::text from pg_foreign_server where srvname = 'ts_ext_postgres_fdw_srv') = 'postgres',
    'server owned by postgres';
  assert (select count(*) from pg_user_mappings where srvname = 'ts_ext_postgres_fdw_srv' and usename = 'postgres') = 1,
    'user mapping for postgres present';
  assert (select ftoptions @> array['schema_name=ts_ext_postgres_fdw', 'table_name=remote_orders']
            from pg_foreign_table where ftrelid = 'ts_ext_postgres_fdw.orders_ft'::regclass),
    'foreign table options preserved';
  assert (select attfdwoptions::text from pg_attribute where attrelid = 'ts_ext_postgres_fdw.orders_ft'::regclass and attname = 'cust')
         = '{column_name=customer}', 'column_name option preserved';
  -- the after-create script grants postgres usage on the wrapper, with grant option
  assert exists (select 1 from pg_foreign_data_wrapper w, aclexplode(w.fdwacl) a
                  where w.fdwname = 'postgres_fdw' and a.grantee = 'postgres'::regrole
                    and a.privilege_type = 'USAGE' and a.is_grantable),
    'postgres holds USAGE WITH GRANT OPTION on postgres_fdw';

  -- reads through the loopback connection
  assert (select count(*) from orders_ft) = 5, 'foreign table row count, got ' || (select count(*) from orders_ft);
  select sum(amount) into tot from orders_ft;
  assert tot = 500.50, 'foreign sum(amount), got ' || tot;
  assert (select cust from orders_ft where id = 3) = 'globex', 'column_name remap reads remote customer column';
  assert (select note is null from orders_ft where id = 2), 'remote NULL arrives as NULL';
  assert (select array_agg(id order by id) from orders_ft where cust = 'globex' and amount > 100) = '{3}',
    'filtered foreign read';
  select c.tier, sum(o.amount) as total into r
    from orders_ft o join local_customers c on c.name = o.cust
   where c.name = 'acme' group by c.tier;
  assert r.tier = 'pro' and r.total = 120.75, format('local/foreign join, got %s %s', r.tier, r.total);
end $$;
commit;
