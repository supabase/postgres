-- ext_pgstattuple populate: exactly 500 rows, never deleted afterwards, so
-- the live tuple count is stable regardless of vacuum timing.
insert into ts_ext_pgstattuple.items select i, 'tag' || (i % 7) from generate_series(1, 500) as s (i);
