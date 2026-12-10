-- ext_intarray populate: id i holds {i%10, i%7, i%3} in both columns (1..100).
set search_path = ts_ext_intarray, extensions, public;

insert into ts_ext_intarray.arrs (id, g, n)
select i, a, a from (select i, array[i % 10, i % 7, i % 3] as a from generate_series(1, 100) as s (i)) q;
