-- core_large_objects setup: a table that records the OIDs of the large objects
-- populate creates (large objects themselves are not schema objects, so
-- teardown needs this list to find them). DDL only, no rows.
create schema ts_core_large_objects;

create table ts_core_large_objects.lobjs (
  id   int primary key,
  loid oid not null
);
