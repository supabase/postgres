-- ext_vector teardown: removes the case's schema. Never drops the extension.
-- Safe to run twice. After it, verify.sql must fail.
drop schema if exists ts_ext_vector cascade;
