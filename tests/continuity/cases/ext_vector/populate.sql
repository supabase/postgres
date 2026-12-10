-- ext_vector populate: 300 deterministic 3-d vectors; every component is a
-- multiple of 0.25, so it is exact in float4. For id i (1..300):
--   [ i * 0.25, (i % 17) * 1.25, ((i * 7) % 23) * 0.75 ]
set search_path = ts_ext_vector, extensions, public;

insert into ts_ext_vector.items (id, tag, embedding)
select i,
       'tag' || (i % 5),
       ('[' || (i * 0.25) || ',' || ((i % 17) * 1.25) || ',' || (((i * 7) % 23) * 0.75) || ']')::vector
from generate_series(1, 300) as s (i);
