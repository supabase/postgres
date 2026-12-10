-- ext_dblink exercise: self-contained. Named connections and temp tables are
-- per backend, so concurrent copies do not collide. Covers connect/query,
-- async queries, cursors, remote errors and a failing connect.
-- Loopback target for the connection the SERVER makes to itself. Defaults to the
-- address and port the server answers on (inet_server_addr/port: inside the
-- container that is its own IP and 5432, not the published client port).
-- Not 127.0.0.1/localhost: pg_hba trusts those, and a non-superuser is refused
-- a connection that never asked for a password. Overrides: CONTINUITY_LOOPBACK_HOST,
-- CONTINUITY_LOOPBACK_PORT. The password comes from PGPASSWORD.
\getenv lb_host CONTINUITY_LOOPBACK_HOST
\getenv lb_port CONTINUITY_LOOPBACK_PORT
\getenv lb_pw PGPASSWORD
\if :{?lb_host} \else \set lb_host '' \endif
\if :{?lb_port} \else \set lb_port '' \endif
\if :{?lb_pw} \else \set lb_pw '' \endif
select coalesce(nullif(:'lb_host', ''), host(inet_server_addr()), 'localhost') as lbh,
       coalesce(nullif(:'lb_port', ''), inet_server_port()::text) as lbp,
       current_database() as lbd, current_user as lbu,
       (:'lb_pw' = '') as lb_nopw,
       to_regnamespace('ts_ext_dblink') is not null as lb_present \gset
\if :lb_nopw
  \if :lb_present
    do $$ begin raise exception 'continuity: ext_dblink: case objects exist but PGPASSWORD is not set (loopback needs it)'; end $$;
  \endif
  \echo continuity: ext_dblink not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif

-- libpq connection string for dblink; each value single-quoted, with \ and ' escaped
select string_agg(k || '=''' || regexp_replace(v, '([\\''])', '\\\1', 'g') || '''', ' ' order by o) as lbc
  from (values (1, 'host', :'lbh'), (2, 'port', :'lbp'), (3, 'dbname', :'lbd'),
               (4, 'user', :'lbu'), (5, 'password', :'lb_pw')) t(o, k, v) \gset

select count(*) = 0 as absent from pg_extension where extname = 'dblink' \gset
\if :absent
create schema if not exists extensions;
create extension dblink with schema extensions;
\endif
set search_path = extensions, public;
select set_config('ts.lbc', :'lbc', false),
       set_config('ts.lbbad', replace(:'lbc', 'port=''' || :'lbp' || '''', 'port=''1'''), false) \gset

do $$
declare
  c text := 'tsx_ext_dblink_' || pg_backend_pid();
  lbc text := current_setting('ts.lbc');
  r record;
  n int;
begin
  assert dblink_connect(c, lbc) = 'OK', 'connect';
  assert dblink_get_connections() @> array[c], 'connection listed';

  -- types and NULL over dblink
  select * into r from dblink(c, $q$select 42, 'héllo'::text, 1.5::numeric, '2024-02-29'::date,
                                     '{"k": [1,2]}'::jsonb, array[1,2,3], null::text$q$)
       as t(i int, s text, n numeric, d date, j jsonb, a int[], z text);
  assert r.i = 42 and r.s = 'héllo' and r.n = 1.5 and r.d = date '2024-02-29' and r.j = '{"k": [1,2]}' and r.a = '{1,2,3}' and r.z is null,
    'typed row round trip';

  -- temp table lives on the remote connection only
  assert dblink_exec(c, 'create temp table tsx_t (id int primary key, v text)') = 'CREATE TABLE', 'remote create temp table';
  assert dblink_exec(c, $q$insert into tsx_t values (1,'a'),(2,'b'),(3,'c')$q$) = 'INSERT 0 3', 'remote insert';
  assert (select count(*) from dblink(c, 'select * from tsx_t') as t(id int, v text)) = 3, 'remote select';
  assert to_regclass('pg_temp.tsx_t') is null, 'temp table is not in the local session';

  -- cursor
  assert dblink_open(c, 'cur', 'select id from tsx_t order by id') = 'OK', 'open cursor';
  assert (select array_agg(id) from dblink_fetch(c, 'cur', 2) as t(id int)) = '{1,2}', 'first fetch';
  assert (select array_agg(id) from dblink_fetch(c, 'cur', 2) as t(id int)) = '{3}', 'second fetch';
  assert dblink_close(c, 'cur') = 'OK', 'close cursor';

  -- async
  assert dblink_send_query(c, 'select id from tsx_t order by id desc') = 1, 'send_query';
  assert (select array_agg(id) from dblink_get_result(c) as t(id int)) = '{3,2,1}', 'async result';
  assert (select count(*) from dblink_get_result(c) as t(id int)) = 0, 'no more results';

  -- remote error is catchable and leaves the connection usable
  begin
    perform * from dblink(c, 'select * from tsx_no_such_table') as t(x int);
    assert false, 'query on a missing remote table should fail';
  exception when undefined_table then
    null;
  end;
  assert dblink_error_message(c) is not null, 'error message accessor works';
  assert (select count(*) from dblink(c, 'select 1') as t(x int)) = 1, 'connection still usable after remote error';

  assert dblink_disconnect(c) = 'OK', 'disconnect';
  assert not coalesce(dblink_get_connections() @> array[c], false), 'connection gone';

  -- connection failure
  begin
    perform dblink_connect(c, current_setting('ts.lbbad'));
    assert false, 'connect to port 1 should fail';
  exception when sqlclient_unable_to_establish_sqlconnection then
    null;
  end;
  assert not coalesce(dblink_get_connections() @> array[c], false), 'no connection registered after failed connect';

end $$;
