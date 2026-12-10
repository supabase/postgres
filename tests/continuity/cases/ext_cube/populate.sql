-- ext_cube populate: a 10x10 grid; id = x*10 + y + 1 holds the point (x, y).
set search_path = ts_ext_cube, extensions, public;

insert into ts_ext_cube.pts (id, c)
select x * 10 + y + 1, cube(array[x, y]::float8[])
from generate_series(0, 9) as xs (x), generate_series(0, 9) as ys (y);
