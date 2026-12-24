-- ext_pgjwt before-major-17: what a customer must do before upgrading to
-- PostgreSQL 17. 17 still ships pgjwt, but the Supabase platform refuses any
-- upgrade to 17 or later while it is installed (an "unsupported_extension"
-- eligibility error), so remove the case's objects, then the extension itself
-- (the one phase that drops an extension). No cascade: if anything else still
-- depends on pgjwt, fail rather than drop it. Safe to run twice.
-- No availability guard: pgjwt is available on 15 and 17 alike.
drop schema if exists ts_ext_pgjwt cascade;
drop extension if exists pgjwt;

do $$
begin
  assert to_regnamespace('ts_ext_pgjwt') is null, 'schema ts_ext_pgjwt still exists';
  assert not exists (select 1 from pg_extension where extname = 'pgjwt'), 'pgjwt is still installed';
end $$;
