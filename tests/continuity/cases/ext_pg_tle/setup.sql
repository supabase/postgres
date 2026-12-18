-- ext_pg_tle setup: pg_tle (it creates its own `pgtle` schema; the version is
-- chosen by the driver), then the trusted-language extension
-- `ts_ext_pg_tle_demo` with versions 1.0 and 1.1 (an update path between them),
-- created at its default version 1.0. All DDL, no rows: pgtle.install_extension()
-- and install_update_path() create functions in the pgtle schema (they are
-- DDL, not table rows), so they live here and not in populate. The after-create
-- script (`grant pgtle_admin to postgres`) is what lets postgres install TLEs.
-- (postgres cannot choose the version in CREATE EXTENSION: supautils ignores
-- `version` for non-superusers with a WARNING, so the default - 1.0 - is installed.)
create extension if not exists pg_tle;

create schema ts_ext_pg_tle;

select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_tle' \gset

select :psch.install_extension(
  'ts_ext_pg_tle_demo', '1.0', 'continuity demo extension',
  $tle$
    create function greet() returns text language sql as $f$ select 'hello from 1.0'::text $f$;
    create function answer() returns int language sql immutable as $f$ select 41 $f$;
    create table notes (id int primary key, body text not null);
  $tle$);

select :psch.install_update_path(
  'ts_ext_pg_tle_demo', '1.0', '1.1',
  $tle$
    create or replace function greet() returns text language sql as $f$ select 'hello from 1.1'::text $f$;
    create or replace function answer() returns int language sql immutable as $f$ select 42 $f$;
    create function added_in_11() returns text language sql as $f$ select 'new'::text $f$;
  $tle$);

create extension ts_ext_pg_tle_demo with schema ts_ext_pg_tle;
