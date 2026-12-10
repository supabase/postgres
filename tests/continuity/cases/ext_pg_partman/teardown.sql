-- ext_pg_partman teardown: removes the case's schema and its partman config
-- rows (dropping a partitioned table does not delete part_config rows, and
-- create_parent on a recreated table would then fail). Never drops the extension.
-- Safe to run twice, and on a database where pg_partman was never installed.
drop schema if exists ts_ext_pg_partman cascade;
select exists (select 1 from pg_extension where extname = 'pg_partman') as has_ext \gset
\if :has_ext
  select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_partman' \gset
  delete from :psch.part_config where parent_table like 'ts\_ext\_pg\_partman.%';
\endif
