-- ext_pgstattuple setup: the extension (extensions schema, Supabase
-- convention) and one table with a primary key. No rows.
create schema if not exists extensions;
create extension if not exists pgstattuple with schema extensions;

create schema ts_ext_pgstattuple;
create table ts_ext_pgstattuple.items (
  id  int primary key,
  tag text not null
);
