-- core_event_triggers verify: read-only. The Supabase platform event triggers and
-- the customer's are present and enabled, the customer's trigger logged the
-- DDL setup ran, and populate's rows are there. (Firing itself is checked by touch/exercise, which can write.)
begin transaction read only;
do $$
declare
  got text[];
begin
  -- platform triggers shipped on the image (enabled = 'O': fires in origin/local sessions)
  select array_agg(evtname || ':' || evtevent || ':' || evtenabled::text order by evtname) into got
    from pg_event_trigger where evtname not like 'ts\_%';
  assert got @> array[
      'issue_graphql_placeholder:sql_drop:O',
      'issue_pg_cron_access:ddl_command_end:O',
      'issue_pg_graphql_access:ddl_command_end:O',
      'issue_pg_net_access:ddl_command_end:O',
      'pgrst_ddl_watch:ddl_command_end:O',
      'pgrst_drop_watch:sql_drop:O'],
    format('platform event triggers missing or not enabled; found %s', got);

  -- customer trigger
  assert (select evtevent = 'ddl_command_end' and evtenabled = 'O' and evtfoid = 'ts_core_event_triggers.log_ddl'::regproc
            from pg_event_trigger where evtname = 'ts_core_event_triggers_evt'),
         'customer event trigger exists, enabled, on ddl_command_end';
  assert (select pg_get_userbyid(evtowner) from pg_event_trigger where evtname = 'ts_core_event_triggers_evt') = 'postgres',
         'customer event trigger is owned by postgres';

  -- it logged setup's CREATE TABLE
  assert (select count(*) from ts_core_event_triggers.log where tag = 'CREATE TABLE' and obj = 'ts_core_event_triggers.probe') = 1,
         'customer trigger logged CREATE TABLE probe exactly once';

  -- populate's rows
  assert (select string_agg(i::text, ',' order by i) from ts_core_event_triggers.probe) = '1,2', 'probe rows 1,2';
end $$;
commit;
