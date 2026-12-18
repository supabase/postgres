-- ext_intarray touch: writes through the table and both indexes, then rolls back.
begin;
set local search_path = ts_ext_intarray, extensions, public;
set local enable_seqscan = off;
do $$
begin
  insert into ts_ext_intarray.arrs (id, g, n) values (1000, '{4242,4243}', '{4242,4243}');
  assert (select array_agg(id) from ts_ext_intarray.arrs where g && '{4242}') = '{1000}', 'GiST finds inserted array';
  assert (select array_agg(id) from ts_ext_intarray.arrs where n @> '{4242,4243}') = '{1000}', 'GIN finds inserted array';
  update ts_ext_intarray.arrs set g = g + 7777, n = n + 7777 where id = 1000;
  assert (select array_agg(id) from ts_ext_intarray.arrs where g @> '{7777}') = '{1000}', 'GiST finds updated array';
  assert (select array_agg(id) from ts_ext_intarray.arrs where n @@ '7777&4242'::query_int) = '{1000}', 'GIN finds updated array';
  delete from ts_ext_intarray.arrs where id = 1000;
  assert (select count(*) from ts_ext_intarray.arrs where n && '{4242,7777}') = 0, 'deleted row gone';
end $$;
rollback;
