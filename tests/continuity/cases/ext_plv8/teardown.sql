-- Guard: plv8 is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'plv8') as avail \gset
\if :avail
\else
  \echo continuity: ext_plv8 not applicable: plv8 is not available on this server
  \quit
\endif

-- ext_plv8 teardown: drop the case's schema (the extension stays).
drop schema if exists ts_ext_plv8 cascade;
