-- ext_ltree touch: writes through the table and both indexes, then rolls back.
begin;
set local search_path = ts_ext_ltree, extensions, public;
set local enable_seqscan = off;
do $$
begin
  insert into ts_ext_ltree.tree (id, path) values (1000, 'Top.Science.Astronomy.Planets');
  assert (select array_agg(id order by id) from ts_ext_ltree.tree where path <@ 'Top.Science.Astronomy') = '{3,4,5,1000}', 'GiST finds inserted descendant';
  update ts_ext_ltree.tree set path = 'Top.Hobbies.Planets' where id = 1000;
  assert (select array_agg(id order by id) from ts_ext_ltree.tree where path <@ 'Top.Hobbies') = '{6,7,1000}', 'GiST finds moved node';
  assert (select id from ts_ext_ltree.tree where path = 'Top.Hobbies.Planets') = 1000, 'btree finds moved node';
  delete from ts_ext_ltree.tree where id = 1000;
  assert (select count(*) from ts_ext_ltree.tree where path ~ '*.Planets') = 0, 'deleted node gone';
end $$;
rollback;
