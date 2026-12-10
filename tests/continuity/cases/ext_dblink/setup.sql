-- ext_dblink setup: dblink and one table that is read/written over a loopback
-- dblink connection. No rows. (No foreign server: postgres has no USAGE on dblink_fdw.)
-- Guard: loopback needs a password (non-superuser); without PGPASSWORD, report n/a.
\getenv lb_pw PGPASSWORD
\if :{?lb_pw} \else \set lb_pw '' \endif
select (:'lb_pw' = '') as lb_nopw \gset
\if :lb_nopw
  \echo continuity: ext_dblink not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
create schema if not exists extensions;
select count(*) = 0 as absent from pg_extension where extname = 'dblink' \gset
\if :absent
create extension dblink with schema extensions;
\endif

create schema ts_ext_dblink;
create table ts_ext_dblink.ledger (
  id      int primary key,
  account text not null,
  balance numeric(10,2) not null
);
