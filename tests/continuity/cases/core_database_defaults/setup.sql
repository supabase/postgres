-- core_database_defaults setup: a snapshot table for the database's collation
-- settings. DDL only; populate.sql records them and verify.sql checks that a
-- transition kept them.
create schema if not exists ts_core_database_defaults;
create table if not exists ts_core_database_defaults.snap (
  datname text primary key,
  datlocprovider "char" not null,
  datcollate text not null,
  datctype text not null,
  -- ICU/builtin locale: datlocale on PG17, daticulocale on PG15; null for libc
  datlocale text
);
