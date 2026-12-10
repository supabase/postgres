-- ext_tcn exercise: triggered_change_notification trigger fires on insert/update/delete without error. Rolled back, so no NOTIFY is ever delivered (the payload cannot be read from the same session).
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'tcn') as need \gset
\if :need
do $$
begin
  create extension if not exists tcn schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_tcn_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create table withpk (a int primary key, b text);
create table nopk (a int);
create trigger t after insert or update or delete on withpk
  for each row execute function triggered_change_notification('tsx_tcn_channel');
create trigger t after insert on nopk
  for each row execute function triggered_change_notification('tsx_tcn_channel');
do $$
begin
  insert into withpk values (1, 'x'), (2, 'y');
  update withpk set b = 'z' where a = 1;
  delete from withpk where a = 2;
  assert (select count(*) from withpk) = 1 and (select b from withpk) = 'z', 'dml through the tcn trigger took effect';
  assert pg_notification_queue_usage() >= 0 and pg_notification_queue_usage() <= 1, 'notification queue usage is a fraction, got ' || pg_notification_queue_usage();
  begin
    insert into nopk values (1);
    assert false, 'tcn on a table without a primary key must raise';
  exception when others then
    assert sqlerrm like '%must be called on a table with a primary key', 'unexpected tcn error: ' || sqlerrm;
  end;
end $$;
rollback;
