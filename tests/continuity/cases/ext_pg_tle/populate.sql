-- ext_pg_tle populate: rows only, into the table the demo extension created
-- (setup.sql installs and creates the extension).
insert into ts_ext_pg_tle.notes (id, body) values (1, 'one'), (2, 'two');
