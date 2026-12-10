-- core_indexes_maintenance verify: read-only. Indexes are valid and ready, the
-- options survived, and index-driven reads agree with sequential reads.
begin transaction read only;
do $$
declare
  seq_n bigint; idx_n bigint; seq_s bigint; idx_s bigint;
begin
  assert (select count(*) from ts_core_indexes_maintenance.items) = 1000, 'row count';

  -- no invalid or not-ready index anywhere in the case schema
  assert not exists (
    select 1 from pg_index i join pg_class c on c.oid = i.indrelid
    where c.relnamespace = 'ts_core_indexes_maintenance'::regnamespace and not (i.indisvalid and i.indisready)),
    'invalid index: ' || (select string_agg(i.indexrelid::regclass::text, ',')
      from pg_index i join pg_class c on c.oid = i.indrelid
      where c.relnamespace = 'ts_core_indexes_maintenance'::regnamespace and not (i.indisvalid and i.indisready));
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indrelid
          where c.relnamespace = 'ts_core_indexes_maintenance'::regnamespace) = 4, 'expected 4 indexes (pk + 3)';

  -- index definitions
  assert (select indisunique from pg_index where indexrelid = 'ts_core_indexes_maintenance.items_email_lower_key'::regclass), 'expression index not unique';
  assert pg_get_indexdef('ts_core_indexes_maintenance.items_email_lower_key'::regclass) like '%lower(email)%', 'expression lost';
  assert pg_get_indexdef('ts_core_indexes_maintenance.items_active_score_idx'::regclass) like '%WHERE%status%active%', 'partial predicate lost';
  assert (select reloptions from pg_class where oid = 'ts_core_indexes_maintenance.items_score_cover_idx'::regclass) = array['fillfactor=70'], 'fillfactor lost';
  assert pg_get_indexdef('ts_core_indexes_maintenance.items_score_cover_idx'::regclass) like '%INCLUDE (status)%', 'include column lost';

  -- toast data intact
  assert (select reltoastrelid <> 0 from pg_class where oid = 'ts_core_indexes_maintenance.items'::regclass), 'items has no toast table';
  assert (select count(*) from ts_core_indexes_maintenance.items where body is not null) = 100, 'toasted rows';
  assert (select min(length(body)) from ts_core_indexes_maintenance.items where body is not null) = 6400, 'toasted body length';
  assert (select body from ts_core_indexes_maintenance.items where id = 10) = (select string_agg(md5('10-' || j), '') from generate_series(1, 200) j), 'toasted body content id 10';

  -- index scans agree with sequential scans, and with literals
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_bitmapscan', 'off', true);
  select count(*), sum(score) into idx_n, idx_s from ts_core_indexes_maintenance.items where status = 'active' and score >= 10;
  perform set_config('enable_seqscan', 'on', true);
  perform set_config('enable_indexscan', 'off', true);
  perform set_config('enable_indexonlyscan', 'off', true);
  perform set_config('enable_bitmapscan', 'off', true);
  select count(*), sum(score) into seq_n, seq_s from ts_core_indexes_maintenance.items where status = 'active' and score >= 10;
  assert idx_n = seq_n and idx_s = seq_s, format('index scan (%s, %s) differs from seq scan (%s, %s)', idx_n, idx_s, seq_n, seq_s);
  assert idx_n = 267 and idx_s = 7883, format('active & score>=10 is (%s, %s), expected (267, 7883)', idx_n, idx_s);

  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_indexonlyscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);
  perform set_config('enable_seqscan', 'off', true);
  assert (select id from ts_core_indexes_maintenance.items where lower(email) = 'user77@example.com') = 77, 'lookup via expression index';
  assert (select count(*) from ts_core_indexes_maintenance.items where score = 7) = 20, 'score = 7 count via covering index';
  assert (select string_agg(status, ',' order by id) from ts_core_indexes_maintenance.items where score = 3 and id < 200) = 'active,inactive,inactive,active', 'covering index status values';
end $$;
commit;
