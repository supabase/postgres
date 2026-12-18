-- core_tables verify: read-only; fails unless populate's data and setup's
-- objects are intact. Expected answers are literals.
begin transaction read only;
set local timezone = 'UTC';

do $$
declare
  a bigint[];
  b bigint[];
begin
  assert (select count(*) from ts_core_tables.customers) = 100, 'customers has 100 rows';
  assert (select count(*) from ts_core_tables.orders) = 300, 'orders has 300 rows';

  -- exact values, one of each type
  assert (select email from ts_core_tables.customers where id = 7) = 'user7@example.com', 'text value';
  assert (select count(*) from ts_core_tables.customers where not active) = 10, 'boolean: 10 inactive';
  assert (select signup from ts_core_tables.customers where id = 31) = date '2024-02-01', 'date value';
  assert (select uid from ts_core_tables.customers where id = 42) = '00000000-0000-0000-0000-000000000042', 'uuid value';
  assert (select prefs from ts_core_tables.customers where id = 4)
         = '{"n": 4, "theme": "dark", "nested": {"k": [4, 5]}}', 'jsonb round trip';
  assert (select prefs #>> '{nested,k,1}' from ts_core_tables.customers where id = 9) = '10', 'jsonb path';
  assert (select tags from ts_core_tables.customers where id = 5) = '{t2,all}', 'text[] value';
  assert (select amount from ts_core_tables.orders where id = 3) = 3.75, 'numeric value';
  assert (select sum(amount) from ts_core_tables.orders) = 56437.50, 'numeric sum';
  assert (select placed_at from ts_core_tables.orders where id = 24) = timestamptz '2024-06-02 12:00:00+00', 'timestamptz value';
  assert (select scores from ts_core_tables.orders where id = 10) = '{10,20,30}', 'int[] value';
  assert (select qty from ts_core_tables.orders where id = 9) = 5, 'int value';
  assert (select count(*) from ts_core_tables.orders where note is null) = 42, 'null notes';

  -- view and function
  assert (select order_count from ts_core_tables.customer_totals where customer_id = 1) = 3, 'view order_count';
  assert (select total from ts_core_tables.customer_totals where customer_id = 1) = 378.75,
         'view total for customer 1';
  assert ts_core_tables.order_total(3, 19.99) = 59.97, 'function result';

  -- constraints and indexes still defined and valid
  assert (select count(*) from pg_constraint
          where conrelid = 'ts_core_tables.orders'::regclass and contype = 'f') = 1, 'orders foreign key exists';
  assert (select count(*) from pg_constraint
          where conrelid = 'ts_core_tables.orders'::regclass and contype = 'c') = 1, 'orders check constraint exists';
  assert (select count(*) from pg_constraint
          where conrelid in ('ts_core_tables.orders'::regclass, 'ts_core_tables.customers'::regclass)
            and contype = 'p') = 2, 'both primary keys exist';
  assert (select count(*) from pg_index
          where indrelid in ('ts_core_tables.orders'::regclass, 'ts_core_tables.customers'::regclass)
            and indisvalid and indisready) = 4, 'four valid indexes (2 pk, 1 unique, 1 btree)';
  assert (select indisunique from pg_index where indexrelid = 'ts_core_tables.customers_email_key'::regclass),
         'email index is unique';

  -- index scan and seq scan return the same rows
  set local enable_indexscan = off; set local enable_bitmapscan = off; set local enable_seqscan = on;
  select array_agg(id order by id) into a from ts_core_tables.orders where customer_id = 17;
  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
  select array_agg(id order by id) into b from ts_core_tables.orders where customer_id = 17;
  assert a = '{17,117,217}', format('seq scan found orders 17, 117, 217; got %s', a);
  assert b = a, format('index scan matches seq scan; got %s', b);
end $$;

commit;
