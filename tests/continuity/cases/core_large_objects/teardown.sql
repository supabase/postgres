-- core_large_objects teardown: unlinks the large objects recorded by populate
-- (dropping the schema would orphan them), then drops the schema. Idempotent:
-- objects already gone (or absent, as on a logical copy) are skipped.
do $$
begin
  if to_regclass('ts_core_large_objects.lobjs') is not null then
    perform lo_unlink(loid) from ts_core_large_objects.lobjs
     where exists (select 1 from pg_largeobject_metadata m where m.oid = loid);
  end if;
end $$;
drop schema if exists ts_core_large_objects cascade;
