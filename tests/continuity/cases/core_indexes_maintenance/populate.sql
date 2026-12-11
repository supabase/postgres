-- core_indexes_maintenance populate: 1000 deterministic rows. status is
-- 'active' for every 3rd id. score = id % 50. body is ~6 kB of non-repeating
-- text for ids divisible by 10 (100 rows), large enough to be toasted.
insert into ts_core_indexes_maintenance.items (id, email, status, score, body)
select i,
       'User' || i || '@Example.com',
       case when i % 3 = 0 then 'active' else 'inactive' end,
       i % 50,
       case when i % 10 = 0
            then (select string_agg(md5(i || '-' || j), '') from generate_series(1, 200) j)
       end
from generate_series(1, 1000) s (i);
