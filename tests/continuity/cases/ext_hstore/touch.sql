-- ext_hstore touch: writes through the table and both indexes, then rolls back.
begin;
set local search_path = ts_ext_hstore, extensions, public;
set local enable_seqscan = off;
do $$
begin
  insert into ts_ext_hstore.docs (id, g, s) values (1000, 'zz=>1, k0=>x', 'zz=>1, k0=>x');
  assert (select array_agg(id) from ts_ext_hstore.docs where g ? 'zz') = '{1000}', 'GIN finds inserted key';
  assert (select array_agg(id) from ts_ext_hstore.docs where s @> 'zz=>1') = '{1000}', 'GiST finds inserted pair';
  update ts_ext_hstore.docs set g = g || 'zz=>2', s = s || 'zz=>2' where id = 1000;
  assert (select count(*) from ts_ext_hstore.docs where g @> 'zz=>1') = 0, 'GIN: old value gone after update';
  assert (select count(*) from ts_ext_hstore.docs where s @> 'zz=>2') = 1, 'GiST finds updated value';
  delete from ts_ext_hstore.docs where g ? 'zz';
  assert (select count(*) from ts_ext_hstore.docs where g ? 'zz') = 0, 'GIN: deleted row gone';
  assert (select count(*) from ts_ext_hstore.docs) = 100, 'back to 100 rows';
end $$;
rollback;
