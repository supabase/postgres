-- core_tables setup: plain-Postgres schema, constraints, indexes, a view and a
-- function. No rows (populate.sql adds them). No extensions needed.
create schema ts_core_tables;

create table ts_core_tables.customers (
  id         bigint primary key,
  email      text not null,
  name       text not null,
  active     boolean not null default true,
  signup     date not null,
  uid        uuid not null,
  prefs      jsonb not null default '{}',
  tags       text[] not null default '{}'
);
create unique index customers_email_key on ts_core_tables.customers (email);

create table ts_core_tables.orders (
  id          bigint primary key,
  customer_id bigint not null references ts_core_tables.customers (id),
  qty         int not null check (qty > 0),
  amount      numeric(12, 2) not null,
  placed_at   timestamptz not null,
  scores      int[] not null default '{}',
  note        text
);
create index orders_customer_idx on ts_core_tables.orders (customer_id, placed_at);

create view ts_core_tables.customer_totals as
select c.id as customer_id, count(o.id) as order_count, coalesce(sum(o.amount), 0) as total
from ts_core_tables.customers c
left join ts_core_tables.orders o on o.customer_id = c.id
group by c.id;

create function ts_core_tables.order_total(p_qty int, p_unit numeric)
returns numeric language sql immutable
as $$ select round(p_qty * p_unit, 2) $$;
