-- core_partitioning populate. Rows sit on and around every boundary.
set search_path to ts_core_partitioning, public, extensions;

insert into events (id, created, kind) values
  (1,  '2024-01-01', 'a'),   -- q1 lower bound (inclusive)
  (2,  '2024-03-31', 'b'),   -- q1 last day
  (3,  '2024-04-01', 'a'),   -- q2 lower bound
  (4,  '2024-06-30', 'c'),   -- q2 last day
  (5,  '2024-07-01', 'a'),   -- q3 (attached later) lower bound
  (6,  '2024-09-30', 'b'),   -- q3 last day
  (7,  '2023-12-31', 'a'),   -- below all bounds -> default
  (8,  '2024-10-01', 'b'),   -- above all bounds -> default
  (9,  '2025-01-01', 'c'),   -- default
  (10, '2024-02-29', 'c'),   -- leap day, q1
  (1,  '2024-05-05', 'a');   -- same id as row 1, different key -> allowed

insert into regions (id, region, amount) values
  (1, 'de', 10.00), (2, 'fr', 20.00), (3, 'es', 30.00),
  (4, 'us', 40.00), (5, 'ca', 50.00), (6, 'us', 60.00);

insert into sessions (id, token) select i, 'tok' || i from generate_series(1, 40) as s (i);

insert into readings (site, day, value) values
  (1, 1, 10), (1, 49, 11), (1, 50, 12), (1, 99, 13), (2, 1, 14), (2, 49, 15);
