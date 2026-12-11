-- core_toast_large_values setup: one table with a column for each TOAST storage
-- strategy (extended, external, main, plain), per-column pglz compression, and
-- (when this build has it) a per-column lz4 column. No rows. No extensions needed.
-- (Large objects live in core_large_objects.)
create schema ts_core_toast_large_values;

create table ts_core_toast_large_values.docs (
  id      int primary key,
  t       text,                                   -- storage extended (the default)
  b       bytea,
  j       jsonb,
  ext     text,                                   -- storage external: out of line, never compressed
  mn      text,                                   -- storage main: compressed, kept in-line if possible
  pl      text,                                   -- storage plain: never compressed, never out of line
  c_pglz  text compression pglz
);

-- (CREATE TABLE ... STORAGE is PG16+, so ALTER for PG15)
alter table ts_core_toast_large_values.docs
  alter column ext set storage external,
  alter column mn set storage main,
  alter column pl set storage plain;

-- lz4 is a build option; a build without it must still pass the rest of the case
do $$
begin
  alter table ts_core_toast_large_values.docs add column c_lz4 text compression lz4;
exception when feature_not_supported then
  raise notice 'continuity: core_toast_large_values skipped: lz4 column (lz4 compression is not available)';
end $$;
