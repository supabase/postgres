-- ext_pg_tle teardown: drops the demo extension, uninstalls it from pg_tle and
-- removes the case schema. Never drops pg_tle. Safe to run twice, and on a
-- database where pg_tle was never installed.
drop extension if exists ts_ext_pg_tle_demo;
select exists (select 1 from pg_extension where extname = 'pg_tle') as has_ext \gset
\if :has_ext
  select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_tle' \gset
  select :psch.uninstall_extension_if_exists('ts_ext_pg_tle_demo');
\endif
drop schema if exists ts_ext_pg_tle cascade;
