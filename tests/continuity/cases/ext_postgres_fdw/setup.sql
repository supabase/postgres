-- ext_postgres_fdw setup: postgres_fdw, a loopback foreign server + user mapping
-- (the server connects back to this same database), a remote table in the case
-- schema, and a foreign table over it (with a remapped column name). No rows.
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
       (:'lb_pw' = '') as lb_nopw \gset
\if :lb_nopw
  \echo continuity: ext_postgres_fdw not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif

create schema if not exists extensions;
select count(*) = 0 as absent from pg_extension where extname = 'postgres_fdw' \gset
\if :absent
create extension postgres_fdw with schema extensions;
\endif

create schema ts_ext_postgres_fdw;

-- the "remote" side is a plain table in this same database
create table ts_ext_postgres_fdw.remote_orders (
  id       int primary key,
  customer text not null,
  amount   numeric(10,2) not null,
  note     text
);
create table ts_ext_postgres_fdw.local_customers (
  name text primary key,
  tier text not null
);

create server ts_ext_postgres_fdw_srv foreign data wrapper postgres_fdw
  options (host :'lbh', port :'lbp', dbname :'lbd', fetch_size '50', use_remote_estimate 'false');
create user mapping for current_user server ts_ext_postgres_fdw_srv
  options (user :'lbu', password :'lb_pw');

create foreign table ts_ext_postgres_fdw.orders_ft (
  id    int,
  cust  text options (column_name 'customer'),
  amount numeric(10,2),
  note  text
) server ts_ext_postgres_fdw_srv
  options (schema_name 'ts_ext_postgres_fdw', table_name 'remote_orders');
