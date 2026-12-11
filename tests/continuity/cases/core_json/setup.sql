-- core_json setup: two identical jsonb tables, one per GIN operator class, so
-- each class can be exercised on its own (a planner pick between two indexes
-- on one table would hide a broken one), plus a btree expression index.
-- No rows (populate.sql adds them). No extensions needed.
create schema ts_core_json;

create table ts_core_json.docs_ops (
  id  int primary key,
  doc jsonb not null
);
create index docs_ops_gin on ts_core_json.docs_ops using gin (doc jsonb_ops);
create index docs_ops_name on ts_core_json.docs_ops ((doc ->> 'name'));

create table ts_core_json.docs_pp (
  id  int primary key,
  doc jsonb not null
);
create index docs_pp_gin on ts_core_json.docs_pp using gin (doc jsonb_path_ops);
