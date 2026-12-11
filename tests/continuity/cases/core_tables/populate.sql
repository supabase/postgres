-- core_tables populate: deterministic rows. 100 customers, 300 orders
-- (3 per customer). Values are pure functions of the id.
insert into ts_core_tables.customers (id, email, name, active, signup, uid, prefs, tags)
select i,
       'user' || i || '@example.com',
       'Customer ' || i,
       i % 10 <> 0,
       date '2024-01-01' + i,
       ('00000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
       jsonb_build_object('theme', case when i % 2 = 0 then 'dark' else 'light' end,
                          'n', i, 'nested', jsonb_build_object('k', array[i, i + 1])),
       array['t' || (i % 3), 'all']
from generate_series(1, 100) as s (i);

insert into ts_core_tables.orders (id, customer_id, qty, amount, placed_at, scores, note)
select o,
       (o - 1) % 100 + 1,
       o % 5 + 1,
       (o * 125)::numeric / 100,
       timestamptz '2024-06-01 12:00:00+00' + make_interval(hours => o),
       array[o, o * 2, o * 3],
       case when o % 7 = 0 then null else 'order ' || o end
from generate_series(1, 300) as s (o);
