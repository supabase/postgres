-- core_event_triggers exercise: customer DDL works with the platform event
-- triggers active, and customer event triggers (ddl_command_end and sql_drop)
-- can be created and fire. Everything is inside a transaction that is rolled
-- back, so the event triggers are invisible to other sessions.
begin;
do $$
declare
  s text := 'tsx_core_event_triggers_' || pg_backend_pid();
begin
  assert (select count(*) from pg_event_trigger where evtenabled = 'O' and evtname in
            ('issue_graphql_placeholder', 'issue_pg_cron_access', 'issue_pg_graphql_access', 'issue_pg_net_access',
             'pgrst_ddl_watch', 'pgrst_drop_watch')) = 6, 'the six platform event triggers are enabled';

  -- ordinary DDL with the platform triggers on
  execute format('create schema %I', s);
  execute format('create table %I.t (a int primary key, b text)', s);
  execute format('alter table %I.t add column c int default 1', s);
  execute format('create index on %I.t (b)', s);
  execute format('create view %I.v as select a from %I.t', s, s);
  execute format('create function %I.f() returns int language sql as ''select 1''', s);
  execute format('alter table %I.t rename column c to d', s);
  execute format('drop view %I.v', s);
  execute format('drop table %I.t', s);

  -- customer event triggers: ddl_command_end and sql_drop
  execute format('create table %I.seen (kind text, tag text, obj text)', s);
  execute format($f$create function %I.on_end() returns event_trigger language plpgsql as $b$
    begin
      insert into %I.seen select 'end', command_tag, object_identity from pg_event_trigger_ddl_commands()
       where schema_name = %L and object_identity not like %L;
    end $b$ $f$, s, s, s, s || '.seen%');
  execute format($f$create function %I.on_drop() returns event_trigger language plpgsql as $b$
    begin
      insert into %I.seen select 'drop', tg_tag, object_identity from pg_event_trigger_dropped_objects()
       where schema_name = %L and object_type = 'table';
    end $b$ $f$, s, s, s);
  execute format('create event trigger %I on ddl_command_end execute function %I.on_end()', s || '_e', s);
  execute format('create event trigger %I on sql_drop execute function %I.on_drop()', s || '_d', s);

  execute format('create table %I.u (a int)', s);
  execute format('alter table %I.u add column b int', s);
  execute format('drop table %I.u', s);

  declare got text[];
  begin
    execute format('select array_agg(kind || '' '' || tag || '' '' || obj order by ctid::text) from %I.seen', s) into got;
    assert got = array[format('end CREATE TABLE %s.u', s), format('end ALTER TABLE %s.u', s), format('drop DROP TABLE %s.u', s)],
           format('customer event triggers saw: %s', got);
  end;

  execute format('alter event trigger %I disable', s || '_e');
  assert (select evtenabled from pg_event_trigger where evtname = s || '_e') = 'D', 'customer event trigger can be disabled';
  execute format('drop event trigger %I', s || '_e');
  execute format('drop event trigger %I', s || '_d');
end $$;
rollback;
