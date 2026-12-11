-- ext_pgroonga teardown: removes the case's schema (and with it the PGroonga
-- indexes). Never drops the extension. Safe to run twice. After it, verify.sql
-- must fail.
drop schema if exists ts_ext_pgroonga cascade;
