-- ext_bloom populate: 3000 deterministic rows. Each column is id modulo a
-- different small prime (a: 7, b: 11, c: 13, d: 17, e: 19, f: 23) and s is one
-- of 40 text values, so equality on several columns selects few rows and a
-- Bloom signature has many collisions to reject on recheck.
insert into ts_ext_bloom.t (id, a, b, c, d, e, f, s)
select i, i % 7, i % 11, i % 13, i % 17, i % 19, i % 23, 'val-' || (i % 40)
from generate_series(1, 3000) as g (i);
