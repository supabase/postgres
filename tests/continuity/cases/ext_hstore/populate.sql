-- ext_hstore populate: 100 rows; row i has keys k(i%5) => i and g => (i%3),
-- plus 'sq' => i*i for even i.
set search_path = ts_ext_hstore, extensions, public;

insert into ts_ext_hstore.docs (id, g, s)
select i, h, h
from (
  select i,
         ('k' || (i % 5) || '=>' || i || ', g=>' || (i % 3)
            || case when i % 2 = 0 then ', sq=>' || (i * i) else '' end)::hstore as h
  from generate_series(1, 100) as s (i)
) q;
