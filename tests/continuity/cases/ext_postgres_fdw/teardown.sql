-- ext_postgres_fdw teardown: idempotent; leaves the extension installed.
-- Guard: loopback needs a password (non-superuser); without PGPASSWORD, report n/a.
\getenv lb_pw PGPASSWORD
\if :{?lb_pw} \else \set lb_pw '' \endif
select (:'lb_pw' = '') as lb_nopw \gset
\if :lb_nopw
  \echo continuity: ext_postgres_fdw not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
drop foreign table if exists ts_ext_postgres_fdw.orders_ft;
drop user mapping if exists for current_user server ts_ext_postgres_fdw_srv;
drop server if exists ts_ext_postgres_fdw_srv cascade;
drop schema if exists ts_ext_postgres_fdw cascade;
