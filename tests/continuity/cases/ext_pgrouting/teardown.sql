-- ext_pgrouting teardown: removes the case's schema. Never drops the
-- extensions. Safe to run twice. After it, verify.sql must fail.
drop schema if exists ts_ext_pgrouting cascade;
