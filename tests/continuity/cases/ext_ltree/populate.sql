-- ext_ltree populate: the manual's 12-node tree plus 100 bulk nodes
-- Top.Bulk.b<i%10>.n<i> (ids 101..200).
set search_path = ts_ext_ltree, extensions, public;

insert into ts_ext_ltree.tree (id, path) values
  (1, 'Top'), (2, 'Top.Science'), (3, 'Top.Science.Astronomy'),
  (4, 'Top.Science.Astronomy.Astrophysics'), (5, 'Top.Science.Astronomy.Cosmology'),
  (6, 'Top.Hobbies'), (7, 'Top.Hobbies.Amateurs_Astronomy'),
  (8, 'Top.Collections'), (9, 'Top.Collections.Pictures'),
  (10, 'Top.Collections.Pictures.Astronomy'),
  (11, 'Top.Collections.Pictures.Astronomy.Stars'),
  (12, 'Top.Collections.Pictures.Astronomy.Galaxies');

insert into ts_ext_ltree.tree (id, path)
select 100 + i, ('Top.Bulk.b' || (i % 10) || '.n' || i)::ltree
from generate_series(1, 100) as s (i);
