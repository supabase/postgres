-- ext_seg touch: writes through the table and GiST index, then rolls back.
begin;
set local search_path = ts_ext_seg, extensions, public;
set local enable_seqscan = off;
do $$
begin
  insert into ts_ext_seg.segs (id, s) values (1000, '500..510');
  assert (select array_agg(id) from ts_ext_seg.segs where s && '505..506'::seg) = '{1000}', 'GiST finds inserted segment';
  update ts_ext_seg.segs set s = '0.5..0.75' where id = 1000;
  assert (select count(*) from ts_ext_seg.segs where s && '505..506'::seg) = 0, 'old range gone';
  assert (select array_agg(id) from ts_ext_seg.segs where s << '1..2'::seg) = '{1000}', 'updated segment found';
  delete from ts_ext_seg.segs where id = 1000;
  assert (select count(*) from ts_ext_seg.segs) = 100, 'back to 100 rows';
end $$;
rollback;
