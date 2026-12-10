-- core_event_triggers teardown: drop the trigger first so no DDL can fire it
-- against a half-dropped schema. Safe to run twice.
drop event trigger if exists ts_core_event_triggers_evt;
drop schema if exists ts_core_event_triggers cascade;
