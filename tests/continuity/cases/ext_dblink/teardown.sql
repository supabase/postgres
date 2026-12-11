-- ext_dblink teardown: idempotent; leaves the extension installed.
-- Guard: loopback needs a password (non-superuser); without PGPASSWORD, report n/a.
\getenv lb_pw PGPASSWORD
\if :{?lb_pw} \else \set lb_pw '' \endif
select (:'lb_pw' = '') as lb_nopw \gset
\if :lb_nopw
  \echo continuity: ext_dblink not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
drop schema if exists ts_ext_dblink cascade;
