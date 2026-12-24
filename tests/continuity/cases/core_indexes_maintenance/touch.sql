-- core_indexes_maintenance touch: maintenance and writes through the existing
-- indexes. REINDEX ... CONCURRENTLY cannot run in a transaction block, so it
-- runs first as plain statements (it leaves the same logical state); the writes
-- afterwards are rolled back so verify.sql still passes.
reindex index concurrently ts_core_indexes_maintenance.items_email_lower_key;
reindex index concurrently ts_core_indexes_maintenance.items_active_score_idx;
reindex table concurrently ts_core_indexes_maintenance.items;

begin;
do $$
declare n bigint;
begin
  assert not exists (
    select 1 from pg_index i join pg_class c on c.oid = i.indrelid
    where c.relnamespace = 'ts_core_indexes_maintenance'::regnamespace and not (i.indisvalid and i.indisready)),
    'invalid index after REINDEX CONCURRENTLY';

  -- the unique expression index still enforces after the rebuild (case-insensitive duplicate)
  begin
    insert into ts_core_indexes_maintenance.items values (2001, 'USER5@EXAMPLE.COM', 'active', 1, null);
    raise exception 'duplicate lower(email) must be rejected';
  exception when unique_violation then null;
  end;
  begin
    insert into ts_core_indexes_maintenance.items values (5, 'other@example.com', 'active', 1, null);
    raise exception 'duplicate primary key must be rejected';
  exception when unique_violation then null;
  end;

  -- new rows are visible through partial and covering indexes
  insert into ts_core_indexes_maintenance.items values (2002, 'new@example.com', 'active', 49, repeat('x', 100));
  perform set_config('enable_seqscan', 'off', true);
  select count(*) into n from ts_core_indexes_maintenance.items where status = 'active' and score = 49;
  assert n = 8, 'active rows with score 49 after insert: ' || n || ', expected 8 (7 + 1)';

  -- transactional maintenance on the real objects
  alter index ts_core_indexes_maintenance.items_score_cover_idx set (fillfactor = 90);
  assert (select reloptions from pg_class where oid = 'ts_core_indexes_maintenance.items_score_cover_idx'::regclass) = array['fillfactor=90'], 'fillfactor not changed';
  reindex table ts_core_indexes_maintenance.items;
  select count(*) into n from ts_core_indexes_maintenance.items;
  assert n = 1001, 'rows after reindex table: ' || n;
  assert (select count(*) from ts_core_indexes_maintenance.items where body is not null) = 101, 'toasted rows after reindex';
end $$;
rollback;
