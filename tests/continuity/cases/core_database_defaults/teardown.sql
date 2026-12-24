-- core_database_defaults teardown: drop the snapshot. Safe to run twice.
drop schema if exists ts_core_database_defaults cascade;
