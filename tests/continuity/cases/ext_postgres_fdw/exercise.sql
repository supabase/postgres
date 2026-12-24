-- ext_postgres_fdw exercise: self-contained and concurrency-safe. Per-backend
-- schema + foreign server over a committed remote table: IMPORT FOREIGN SCHEMA,
-- type round trips, writes, remote atomicity on rollback, clean connection failure.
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
       to_regnamespace('ts_ext_postgres_fdw') is not null as lb_present \gset
\if :lb_nopw
  \if :lb_present
    do $$ begin raise exception 'continuity: ext_postgres_fdw: case objects exist but PGPASSWORD is not set (loopback needs it)'; end $$;
  \endif
  \echo continuity: ext_postgres_fdw not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
select 'tsx_ext_postgres_fdw_' || pg_backend_pid() as sch, 'tsx_ext_postgres_fdw_' || pg_backend_pid() || '_dead' as dead, 'tsx_ext_postgres_fdw_' || pg_backend_pid() || '_imp' as imp \gset

create schema if not exists extensions;
select count(*) = 0 as absent from pg_extension where extname = 'postgres_fdw' \gset
\if :absent
create extension postgres_fdw with schema extensions;
\endif

create schema :"sch";
set search_path = :"sch", extensions, public;

create table remote_types (
  id   int primary key,
  t    text,
  n    numeric(12,4),
  b    boolean,
  d    date,
  ts   timestamptz,
  j    jsonb,
  arr  int[],
  ba   bytea
);
insert into remote_types values
  (1, 'héllo ''quoted'' \ back', 12345.6789, true, '2024-02-29', '2024-02-29 12:34:56+00',
   '{"a": [1, 2, {"b": null}]}', '{1,2,3}', '\xdeadbeef'),
  (2, null, null, null, null, null, null, null, null);

create server :"sch" foreign data wrapper postgres_fdw
  options (host :'lbh', port :'lbp', dbname :'lbd');
create user mapping for current_user server :"sch" options (user :'lbu', password :'lb_pw');

create schema :"imp";
import foreign schema :"sch" limit to (remote_types) from server :"sch" into :"imp";
set search_path = :"imp", extensions, public;

do $$
declare
  r record;
begin
  assert (select count(*) from pg_foreign_table where ftrelid = 'remote_types'::regclass) = 1,
    'import foreign schema created the foreign table';
  assert (select count(*) from pg_attribute where attrelid = 'remote_types'::regclass and attnum > 0 and not attisdropped) = 9,
    'import foreign schema created all 9 columns';

  -- type round trip
  select * into r from remote_types where id = 1;
  assert r.t = E'héllo \'quoted\' \\ back', 'text round trip, got ' || r.t;
  assert r.n = 12345.6789, 'numeric round trip, got ' || r.n;
  assert r.b, 'boolean round trip';
  assert r.d = date '2024-02-29', 'date round trip, got ' || r.d;
  assert r.ts = timestamptz '2024-02-29 12:34:56+00', 'timestamptz round trip, got ' || r.ts;
  assert r.j = '{"a": [1, 2, {"b": null}]}'::jsonb, 'jsonb round trip, got ' || r.j;
  assert r.arr = '{1,2,3}', 'int[] round trip, got ' || r.arr;
  assert r.ba = '\xdeadbeef'::bytea, 'bytea round trip, got ' || r.ba;
  select * into r from remote_types where id = 2;
  assert r.t is null and r.n is null and r.j is null and r.arr is null, 'NULLs round trip';

  -- writes land in the remote table; a pushed-down update too
  insert into remote_types (id, t, n) values (3, 'three', 3.5);
  update remote_types set n = n * 2 where id = 3;
  assert (select n from remote_types where id = 3) = 7.0000, 'foreign update visible, got ' || (select n from remote_types where id = 3);
  delete from remote_types where id = 3;
  assert (select count(*) from remote_types) = 2, 'foreign delete visible';
end $$;

-- a rolled-back local transaction rolls back the remote one too
begin;
insert into remote_types (id, t) values (10, 'ghost');
do $$ begin assert (select count(*) from remote_types) = 3, 'ghost row visible inside transaction'; end $$;
rollback;
do $$
begin
  assert (select count(*) from remote_types) = 2, 'remote insert rolled back with the local transaction';
end $$;

-- foreign server that cannot connect fails cleanly
create server :"dead" foreign data wrapper postgres_fdw options (host :'lbh', port '1', dbname :'lbd');
create user mapping for current_user server :"dead" options (user :'lbu', password :'lb_pw');
create foreign table dead_ft (id int) server :"dead" options (schema_name 'pg_catalog', table_name 'pg_namespace');
do $$
begin
  perform count(*) from dead_ft;
  assert false, 'query through an unreachable server should fail';
exception when sqlclient_unable_to_establish_sqlconnection then
  null;
end $$;

-- cleanup
drop server :"dead" cascade;
drop server :"sch" cascade;
drop schema :"imp" cascade;
drop schema :"sch" cascade;
