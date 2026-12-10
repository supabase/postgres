-- core_text_indexes teardown: removes everything setup and populate created.
-- Safe to run twice. After it, verify.sql must fail.
drop schema if exists ts_core_text_indexes cascade;
