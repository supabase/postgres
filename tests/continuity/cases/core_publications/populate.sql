-- core_publications populate: deterministic rows (a publication does not
-- change what is stored; this proves the tables stay usable and replicable).
insert into ts_core_publications.t_default select i, 'd' || i from generate_series(1, 5) s (i);
insert into ts_core_publications.t_full select i, 'f' || i from generate_series(1, 5) s (i);
insert into ts_core_publications.t_index select i, 'code' || i, 'i' || i from generate_series(1, 5) s (i);
insert into ts_core_publications.t_filtered values
  (1, 'eu', 10, 'a'), (2, 'us', -5, 'b'), (3, 'eu', 0, 'c'), (4, 'us', 40, 'd');
insert into ts_core_publications.t_part select i, 'p' || i from generate_series(95, 104) s (i);
