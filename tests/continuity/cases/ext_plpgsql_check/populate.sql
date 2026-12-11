-- ext_plpgsql_check populate: rows so the functions have something to read.
insert into ts_ext_plpgsql_check.items (id, qty) values (1, 10), (2, 20);
