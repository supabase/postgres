-- ext_pg_walinspect exercise: postgres (not a superuser) can call the
-- walinspect functions, and they decode the WAL we just generated. Only
-- bounded, relative ranges are read: from the end of a record we emitted
-- (a valid record boundary) to the current flush position. Other sessions'
-- records inside the range are ignored; only lower bounds are asserted.
create schema if not exists extensions;
create extension if not exists pg_walinspect with schema extensions;
set search_path = public, extensions;

do $$
begin
  assert has_function_privilege('postgres', 'pg_get_wal_records_info(pg_lsn, pg_lsn)', 'execute'),
    'postgres can execute pg_get_wal_records_info';
  assert has_function_privilege('postgres', 'pg_get_wal_stats(pg_lsn, pg_lsn, boolean)', 'execute'),
    'postgres can execute pg_get_wal_stats';
end $$;

-- a committed transactional logical message: its commit forces a flush
select set_config('ts.start_lsn', pg_logical_emit_message(true, 'tsx_ext_pg_walinspect_' || pg_backend_pid(), 'x')::text, false);
select set_config('ts.end_lsn', pg_current_wal_flush_lsn()::text, false);

do $$
declare
  s pg_lsn := current_setting('ts.start_lsn');
  e pg_lsn := current_setting('ts.end_lsn');
  n int;
begin
  assert e >= s, format('flush LSN %s is not behind emitted record end %s', e, s);
  select count(*) into n from pg_get_wal_records_info(s, e);
  assert n >= 1, 'at least the commit record is decoded, got ' || n;
  assert exists (select 1 from pg_get_wal_records_info(s, e)
                  where resource_manager = 'Transaction' and record_length > 0 and start_lsn >= s),
    'a Transaction (commit) record with a length is in the range';
  assert exists (select 1 from pg_get_wal_stats(s, e) where count >= 1),
    'pg_get_wal_stats reports at least one resource manager with records';

  -- a start in the future is an error, not an empty result
  begin
    perform count(*) from pg_get_wal_records_info(e + 1024 * 1024 * 1024, e + 2 * 1024 * 1024 * 1024);
    raise exception 'a future start LSN must be rejected';
  exception when others then
    assert sqlerrm like '%future%' or sqlstate <> 'P0001', 'future LSN rejected with: ' || sqlerrm;
  end;
end $$;
