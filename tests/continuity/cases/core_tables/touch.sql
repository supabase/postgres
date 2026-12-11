-- core_tables touch: writes through the populated objects, asserts effects,
-- then rolls back so verify.sql still passes.
begin;
do $$
begin
  insert into ts_core_tables.customers (id, email, name, signup, uid)
  values (1001, 'new@example.com', 'New', date '2025-01-01', '11111111-1111-1111-1111-111111111111');
  insert into ts_core_tables.orders (id, customer_id, qty, amount, placed_at)
  values (1001, 1001, 2, 10.50, timestamptz '2025-01-01 00:00:00+00');
  assert (select count(*) from ts_core_tables.customers) = 101, 'customer inserted';
  assert (select total from ts_core_tables.customer_totals where customer_id = 1001) = 10.50, 'view sees the new order';
  assert (select id from ts_core_tables.customers where email = 'new@example.com') = 1001, 'found through unique index';
  assert (select prefs from ts_core_tables.customers where id = 1001) = '{}', 'column default applied';

  update ts_core_tables.orders set amount = amount + 1 where customer_id = 1;
  assert (select sum(amount) from ts_core_tables.orders where customer_id = 1) = 381.75, 'update through the old index';

  delete from ts_core_tables.orders where customer_id = 2;
  assert (select count(*) from ts_core_tables.orders) = 298, 'delete removed 2 orders (+1 inserted)';
  assert (select order_count from ts_core_tables.customer_totals where customer_id = 2) = 0, 'view sees the delete';
end $$;

do $$ begin
  insert into ts_core_tables.orders (id, customer_id, qty, amount, placed_at)
  values (1002, 999999, 1, 1, now());
  raise exception 'foreign key should have rejected the order';
exception when foreign_key_violation then null;
end $$;

do $$ begin
  insert into ts_core_tables.orders (id, customer_id, qty, amount, placed_at)
  values (1003, 1, 0, 1, now());
  raise exception 'check constraint should have rejected qty 0';
exception when check_violation then null;
end $$;

do $$ begin
  insert into ts_core_tables.customers (id, email, name, signup, uid)
  values (1004, 'user1@example.com', 'Dup', date '2025-01-01', '22222222-2222-2222-2222-222222222222');
  raise exception 'unique index should have rejected the duplicate email';
exception when unique_violation then null;
end $$;
rollback;
