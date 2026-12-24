-- core_views_matviews setup: a dependency chain of views over renamed columns,
-- an auto-updatable view WITH CHECK OPTION, security_invoker / security_barrier
-- views over an RLS table, materialized views (one with a unique index so it can
-- be refreshed CONCURRENTLY, one created WITH NO DATA) and rewrite rules on a
-- view and a table. No rows (populate.sql adds them).
create schema ts_core_views_matviews;
set search_path to ts_core_views_matviews, public, extensions;

create table products (
  id     int primary key,
  title  text not null,
  price  numeric(10, 2) not null,
  active boolean not null default true
);
create table sales (
  id         int primary key,
  product_id int not null references products (id),
  qty        int not null,
  sold_on    date not null
);

create view v_active_products as
  select id, title, price, active from products where active
  with local check option;

-- after this rename the view above still exposes the column as "title"
alter table products rename column title to name;

-- dependency chain: sales_detail -> daily_totals -> big_days
create view v_sales_detail as
  select s.id as sale_id, s.sold_on, p.name, s.qty, s.qty * p.price as amount
  from sales s join products p on p.id = s.product_id;
create view v_daily_totals as
  select sold_on, count(*) as n, sum(amount) as total from v_sales_detail group by sold_on;
create view v_big_days as
  select * from v_daily_totals where total >= 100;

-- materialized views
create materialized view mv_product_sales as
  select p.id as product_id, p.name,
         coalesce(sum(s.qty), 0)::int as units,
         coalesce(sum(s.qty * p.price), 0.00) as revenue
  from products p left join sales s on s.product_id = p.id
  group by p.id, p.name
  with no data;
create unique index mv_product_sales_pk on mv_product_sales (product_id);
create materialized view mv_never_refreshed as
  select count(*) as n from sales
  with no data;

-- rules: soft delete on a table, INSERT redirect on a view
create rule products_soft_delete as on delete to products
  do instead update products set active = false where id = old.id;
create view v_product_names as select id, name from products;
create rule product_names_ins as on insert to v_product_names
  do instead insert into products (id, name, price) values (new.id, new.name, 0);

-- security_invoker / definer / barrier views over an RLS table
create table ledger (
  id      int primary key,
  owner   text not null,
  amount  int not null,
  visible boolean not null
);
alter table ledger enable row level security;
create policy ledger_visible on ledger for select to authenticated using (visible);
create view v_ledger_definer as select id, amount from ledger;
create view v_ledger_invoker with (security_invoker = true) as select id, amount from ledger;
create view v_ledger_barrier with (security_barrier = true) as select id, amount from ledger where amount > 0;

grant usage on schema ts_core_views_matviews to authenticated;
grant select on ledger, v_ledger_definer, v_ledger_invoker, v_ledger_barrier to authenticated;
