-- Guard: plv8 is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'plv8') as avail \gset
\if :avail
\else
  \echo continuity: ext_plv8 not applicable: plv8 is not available on this server
  \quit
\endif

-- ext_plv8 before-major-17: what a customer must do before upgrading to
-- PostgreSQL 17, which does not ship plv8: the platform refuses the
-- upgrade while any function uses language plv8.
-- Remove the case's objects, then the extension itself (the one phase that
-- drops an extension). No cascade: if anything else still depends on plv8, fail
-- rather than drop it. Safe to run twice.
drop schema if exists ts_ext_plv8 cascade;
drop extension if exists plv8;

do $$
begin
  assert to_regnamespace('ts_ext_plv8') is null, 'schema ts_ext_plv8 still exists';
  assert not exists (select 1 from pg_extension where extname = 'plv8'), 'plv8 is still installed';
end $$;
