-- core_event_triggers setup: a customer event trigger that logs DDL on objects in
-- schema ts_core_event_triggers (and only those, so other sessions' DDL never
-- touches the log table). SECURITY DEFINER so any role's DDL can run it.
create schema ts_core_event_triggers;

create table ts_core_event_triggers.log (
  n   int generated always as identity primary key,
  tag text not null,
  obj text not null
);

create function ts_core_event_triggers.log_ddl() returns event_trigger
  language plpgsql security definer set search_path = pg_catalog as $$
declare r record;
begin
  for r in select command_tag, object_identity, schema_name from pg_event_trigger_ddl_commands() loop
    if r.schema_name = 'ts_core_event_triggers' then
      insert into ts_core_event_triggers.log (tag, obj) values (r.command_tag, r.object_identity);
    end if;
  end loop;
end $$;

create event trigger ts_core_event_triggers_evt on ddl_command_end
  execute function ts_core_event_triggers.log_ddl();

-- DDL the customer trigger must log (created here, not in populate, because
-- populate must be rows only). The trigger's own log row is therefore written
-- by setup, on whichever node runs it.
create table ts_core_event_triggers.probe (i int);
