-- ext_seg populate: 100 segments; id i holds i .. i+3.
set search_path = ts_ext_seg, extensions, public;

insert into ts_ext_seg.segs (id, s)
select i, (i || '..' || (i + 3))::seg from generate_series(1, 100) as g (i);
