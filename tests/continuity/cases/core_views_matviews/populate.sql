-- core_views_matviews populate. Sales per day: 2024-03-01 -> 10*2 + 25.50*1 = 45.50,
-- 2024-03-02 -> 100*2 = 200.00 and 10*3 = 30.00 (total 230.00, a "big day").
set search_path to ts_core_views_matviews, public, extensions;

insert into products (id, name, price, active) values
  (1, 'Widget', 10.00, true),
  (2, 'Gadget', 25.50, true),
  (3, 'Doohickey', 5.00, false),
  (4, 'Gizmo', 100.00, true);
insert into sales (id, product_id, qty, sold_on) values
  (1, 1, 2, '2024-03-01'),
  (2, 2, 1, '2024-03-01'),
  (3, 4, 2, '2024-03-02'),
  (4, 1, 3, '2024-03-02');

refresh materialized view mv_product_sales;   -- fresh; mv_never_refreshed stays unpopulated

insert into ledger values (1, 'a', 100, true), (2, 'b', -5, false), (3, 'c', 70, true), (4, 'd', 30, false);
