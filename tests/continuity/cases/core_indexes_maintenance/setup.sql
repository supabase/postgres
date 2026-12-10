-- core_indexes_maintenance setup: a table with a toasted column and the common
-- index flavors: unique expression index, partial index, covering index with
-- a reduced fillfactor. DDL only, no rows.
create schema ts_core_indexes_maintenance;

create table ts_core_indexes_maintenance.items (
  id     int primary key,
  email  text not null,
  status text not null,
  score  int  not null,
  body   text
);

create unique index items_email_lower_key on ts_core_indexes_maintenance.items (lower(email));
create index items_active_score_idx on ts_core_indexes_maintenance.items (score) where status = 'active';
create index items_score_cover_idx on ts_core_indexes_maintenance.items (score) include (status) with (fillfactor = 70);
