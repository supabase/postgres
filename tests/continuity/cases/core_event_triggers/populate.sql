-- core_event_triggers populate: rows only (the DDL the customer trigger logs is
-- in setup.sql). Two rows in the probe table.
insert into ts_core_event_triggers.probe (i) values (1), (2);
