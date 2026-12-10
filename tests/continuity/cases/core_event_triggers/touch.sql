-- core_event_triggers touch: the customer trigger still fires on new DDL, next to
-- the platform triggers. Rolled back (event trigger effects roll back with the DDL).
begin;
alter table ts_core_event_triggers.probe add column j int;
create index probe_j on ts_core_event_triggers.probe (j);
do $$
declare got text[];
begin
  select array_agg(tag || ' ' || obj order by n) into got from ts_core_event_triggers.log where n > 1;
  assert got = array['ALTER TABLE ts_core_event_triggers.probe', 'CREATE INDEX ts_core_event_triggers.probe_j'],
         format('log after DDL: %s', got);
end $$;
alter event trigger ts_core_event_triggers_evt disable;
alter table ts_core_event_triggers.probe add column k int;
do $$
begin
  assert (select count(*) from ts_core_event_triggers.log) = 3, 'a disabled trigger must not fire';
end $$;
rollback;
