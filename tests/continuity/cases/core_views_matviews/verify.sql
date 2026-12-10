-- core_views_matviews verify: read-only. Views must still answer correctly over
-- the dependency chain, the materialized view must hold data (and the never
-- refreshed one must still be unpopulated), rules must still exist, and
-- security_invoker / definer semantics must hold per role. Not asserted: whether a
-- materialized view is stale: a logical restore re-runs REFRESH, a physical copy
-- keeps the stored rows, and populate leaves it fresh so both agree.
begin transaction read only;
set local search_path to ts_core_views_matviews, public, extensions;

do $$
begin
  -- views over the (renamed) column and with check option
  assert (select array_agg(id order by id) from v_active_products) = '{1,2,4}', 'v_active_products hides inactive rows';
  assert (select array_agg(attname::text order by attnum) from pg_attribute where attrelid = 'v_active_products'::regclass and attnum > 0)
         = '{id,title,price,active}', 'view keeps its original output column name "title" after the base column rename';
  assert (select array_agg(attname::text order by attnum) from pg_attribute where attrelid = 'products'::regclass and attnum > 0 and not attisdropped)
         = '{id,name,price,active}', 'base column was renamed to name';
  assert (select title from v_active_products where id = 2) = 'Gadget', 'view reads renamed column';
  assert 'check_option=local' = any (select unnest(reloptions) from pg_class where oid = 'v_active_products'::regclass), 'check option preserved';

  -- dependency chain
  assert (select array_agg(sold_on || ':' || n || ':' || total order by sold_on) from v_daily_totals) = '{2024-03-01:2:45.50,2024-03-02:2:230.00}',
         'v_daily_totals over v_sales_detail, got ' || (select array_agg(sold_on || ':' || n || ':' || total order by sold_on)::text from v_daily_totals);
  assert (select array_agg(sold_on::text) from v_big_days) = '{2024-03-02}', 'v_big_days (view on view on view)';
  assert (select sale_id from v_sales_detail where name = 'Gizmo') = 3, 'v_sales_detail join';
  -- pg_depend chain intact: the top view depends (via its rewrite rule) on the middle one
  assert exists (select 1 from pg_depend d join pg_rewrite rw on rw.oid = d.objid
                  where rw.ev_class = 'v_big_days'::regclass and d.refobjid = 'v_daily_totals'::regclass),
         'v_big_days is recorded as depending on v_daily_totals';
  assert exists (select 1 from pg_depend d join pg_rewrite rw on rw.oid = d.objid
                  where rw.ev_class = 'v_daily_totals'::regclass and d.refobjid = 'v_sales_detail'::regclass),
         'v_daily_totals is recorded as depending on v_sales_detail';
end $$;

-- materialized views
do $$
declare
  ok boolean := false;
begin
  assert (select ispopulated from pg_matviews where schemaname = 'ts_core_views_matviews' and matviewname = 'mv_product_sales'), 'mv_product_sales is populated';
  assert (select array_agg(product_id || ':' || name || ':' || units || ':' || revenue order by product_id) from mv_product_sales)
         = '{1:Widget:5:50.00,2:Gadget:1:25.50,3:Doohickey:0:0.00,4:Gizmo:2:200.00}', 'mv_product_sales rows';
  assert (select count(*) from pg_indexes where schemaname = 'ts_core_views_matviews' and tablename = 'mv_product_sales' and indexname = 'mv_product_sales_pk') = 1,
         'matview keeps its unique index';
  assert (select i.indisunique from pg_index i where i.indexrelid = 'mv_product_sales_pk'::regclass), 'index is unique (CONCURRENTLY refresh needs it)';
  assert not (select ispopulated from pg_matviews where schemaname = 'ts_core_views_matviews' and matviewname = 'mv_never_refreshed'),
         'mv_never_refreshed is still WITH NO DATA';
  begin
    perform * from mv_never_refreshed;
  exception when object_not_in_prerequisite_state then ok := true; end;
  assert ok, 'selecting from an unpopulated matview must raise object_not_in_prerequisite_state';
end $$;

-- rules
do $$
begin
  assert (select count(*) from pg_rules where schemaname = 'ts_core_views_matviews' and rulename in ('products_soft_delete', 'product_names_ins')) = 2,
         'both rules exist';
  assert (select is_instead from pg_rewrite where ev_class = 'products'::regclass and rulename = 'products_soft_delete'), 'soft-delete rule is INSTEAD';
  assert (select ev_type from pg_rewrite where ev_class = 'v_product_names'::regclass and rulename = 'product_names_ins') = '3', 'redirect rule is on INSERT';
  assert (select ev_type from pg_rewrite where ev_class = 'products'::regclass and rulename = 'products_soft_delete') = '4', 'soft-delete rule is on DELETE';
  assert (select array_agg(name order by id) from v_product_names) = '{Widget,Gadget,Doohickey,Gizmo}', 'view with an INSERT rule reads the base table';
end $$;

-- security_invoker vs definer vs barrier, as each role
do $$
begin
  assert (select array_agg(id order by id) from v_ledger_definer) = '{1,2,3,4}', 'owner sees every ledger row';
  assert (select array_agg(id order by id) from v_ledger_invoker) = '{1,2,3,4}', 'owner bypasses RLS through the invoker view';
  assert 'security_invoker=true' = any (select unnest(reloptions) from pg_class where oid = 'v_ledger_invoker'::regclass), 'security_invoker option preserved';
  assert 'security_barrier=true' = any (select unnest(reloptions) from pg_class where oid = 'v_ledger_barrier'::regclass), 'security_barrier option preserved';
  assert not exists (select 1 from pg_class where oid = 'v_ledger_definer'::regclass and reloptions is not null), 'definer view has no options';
end $$;

set local role authenticated;
do $$
begin
  assert current_user = 'authenticated', 'running as authenticated';
  assert (select array_agg(id order by id) from v_ledger_definer) = '{1,2,3,4}',
         'definer view runs as its owner: authenticated sees ALL rows through it';
  assert (select array_agg(id order by id) from v_ledger_invoker) = '{1,3}',
         'security_invoker view applies authenticated''s RLS: only visible rows';
  assert (select array_agg(id order by id) from ledger) = '{1,3}', 'direct table read is filtered by the policy';
  assert (select array_agg(id order by id) from v_ledger_barrier) = '{1,3,4}', 'security_barrier view (definer): amount > 0 rows regardless of RLS';
end $$;
reset role;

commit;
