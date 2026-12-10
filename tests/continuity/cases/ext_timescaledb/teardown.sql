-- Guard: timescaledb is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'timescaledb') as avail \gset
\if :avail
\else
  \echo continuity: ext_timescaledb not applicable: timescaledb is not available on this server
  \quit
\endif

-- ext_timescaledb teardown: drop the hypertable and its chunks (the extension stays).
drop schema if exists ts_ext_timescaledb cascade;
