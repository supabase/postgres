-- ext_plpgsql_check teardown: drops the case schema. Never drops the extension.
-- Safe to run twice.
drop schema if exists ts_ext_plpgsql_check cascade;
