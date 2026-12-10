-- Guard: timescaledb is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'timescaledb') as avail \gset
\if :avail
\else
  \echo continuity: ext_timescaledb not applicable: timescaledb is not available on this server
  \quit
\endif

-- ext_timescaledb populate: 3 days of readings, one per 10 minutes (432 rows).
-- Reading i is at 2024-01-01 00:00 UTC + 10 min * i, from sensor 1 + i % 2,
-- with temperature i. Day d holds i = 144d .. 144d+143, hour h holds 6h .. 6h+5.
set timezone = 'UTC';
insert into ts_ext_timescaledb.readings
select timestamptz '2024-01-01 00:00:00+00' + i * interval '10 minutes',
       1 + i % 2,
       i
  from generate_series(0, 431) as s (i);
