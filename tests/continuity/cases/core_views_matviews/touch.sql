-- core_views_matviews touch: write through views and rules, refresh the
-- materialized view CONCURRENTLY, prove the dependency protection, roll back.
begin;
set local search_path to ts_core_views_matviews, public, extensions;
do $$
begin
  -- auto-updatable view with CHECK OPTION: writes reach the renamed base column
  insert into v_active_products (id, title, price) values (5, 'Thing', 1.00);
  assert (select name from products where id = 5) = 'Thing', 'insert through the view reaches the renamed base column';
  update v_active_products set price = 2.00 where id = 5;
  assert (select price from products where id = 5) = 2.00, 'update through the view';
  -- the check option refuses rows the view would not show
  begin
    insert into v_active_products (id, title, price, active) values (6, 'Hidden', 1.00, false);
    raise exception 'WITH CHECK OPTION accepted an invisible row';
  exception when with_check_option_violation then null; end;
  begin
    update v_active_products set active = false where id = 5;
    raise exception 'WITH CHECK OPTION accepted an update that hides the row';
  exception when with_check_option_violation then null; end;

  -- rule on a view: INSERT redirected to the base table
  insert into v_product_names (id, name) values (7, 'Ruled');
  assert (select price from products where id = 7) = 0, 'INSERT rule on the view wrote the base table with its default price';

  -- rule on a table: DELETE becomes a soft delete
  delete from products where id = 1;
  assert (select active from products where id = 1) = false, 'DELETE rule turned the delete into a soft delete';
  assert (select count(*) from products) = 6, 'no product row removed by the DELETE rule (4 + 2 inserted)';
  assert (select array_agg(id order by id) from v_active_products) = '{2,4,5,7}', 'soft-deleted product left the view';

  -- views see new rows through the whole chain
  insert into sales (id, product_id, qty, sold_on) values (100, 2, 4, '2024-03-01');   -- +102.00 on 2024-03-01
  assert (select total from v_daily_totals where sold_on = '2024-03-01') = 147.50, 'chain sees the new sale';
  assert (select array_agg(sold_on order by sold_on) from v_big_days) = '{2024-03-01,2024-03-02}', 'v_big_days picks up the first day';

  -- matview is stale until refreshed, then CONCURRENTLY refresh works via its unique index
  assert (select units from mv_product_sales where product_id = 2) = 1, 'matview unchanged before refresh';
  refresh materialized view concurrently mv_product_sales;
  assert (select units from mv_product_sales where product_id = 2) = 5, 'refresh concurrently picked up the sale';
  assert (select revenue from mv_product_sales where product_id = 2) = 127.50, 'refreshed revenue';
  refresh materialized view mv_never_refreshed;
  assert (select n from mv_never_refreshed) = 5, 'first refresh populates the NO DATA matview';
  begin
    refresh materialized view concurrently mv_never_refreshed;   -- no unique index
    raise exception 'REFRESH CONCURRENTLY without a unique index succeeded';
  exception when object_not_in_prerequisite_state then null; end;

  -- dependency protection
  begin
    drop view v_sales_detail;
    raise exception 'dropped a view that others depend on';
  exception when dependent_objects_still_exist then null; end;
  begin
    drop table products;
    raise exception 'dropped a table that views depend on';
  exception when dependent_objects_still_exist then null; end;
  begin
    alter table products alter column price type int;
    raise exception 'altered the type of a column used by views';
  exception when feature_not_supported then null; end;
end $$;

-- invoker semantics follow data changes
update ledger set visible = true where id = 2;
set local role authenticated;
do $$
begin
  assert (select array_agg(id order by id) from v_ledger_invoker) = '{1,2,3}', 'invoker view follows the changed RLS visibility';
end $$;
reset role;
rollback;
