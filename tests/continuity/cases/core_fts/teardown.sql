-- core_fts teardown: removes the table, configuration and dictionary (they live
-- in the schema). Safe to run twice.
drop schema if exists ts_core_fts cascade;
