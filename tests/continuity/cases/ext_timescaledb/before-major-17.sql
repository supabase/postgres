-- Guard: timescaledb is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'timescaledb') as avail \gset
\if :avail
\else
  \echo continuity: ext_timescaledb not applicable: timescaledb is not available on this server
  \quit
\endif

-- ext_timescaledb before-major-17: what a customer must do before upgrading to
-- PostgreSQL 17, which does not ship timescaledb: Supabase's upgrade guide
-- requires disabling it first.
-- Remove the case's objects, then the extension itself (the one phase that
-- drops an extension). No cascade: if anything else still depends on timescaledb, fail
-- rather than drop it. Safe to run twice.
drop schema if exists ts_ext_timescaledb cascade;
-- timescaledb asks for DROP EXTENSION to be the first command of a session
-- (dropping the hypertables above loaded its library into this one).
\connect
drop extension if exists timescaledb;

do $$
begin
  assert to_regnamespace('ts_ext_timescaledb') is null, 'schema ts_ext_timescaledb still exists';
  assert not exists (select 1 from pg_extension where extname = 'timescaledb'), 'timescaledb is still installed';
end $$;
