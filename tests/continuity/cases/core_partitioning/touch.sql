-- core_partitioning touch: route new rows, move rows between partitions, hit
-- the rejection paths, then roll everything back.
begin;
set local search_path to ts_core_partitioning, public, extensions;
do $$
declare
  r text;
begin
  -- routing of new rows
  insert into events (id, created, kind) values (100, '2024-02-02', 'x'), (101, '2024-08-08', 'x'), (102, '2030-01-01', 'x');
  select string_agg(c.relname, ',' order by c.relname) into r
    from events e join pg_class c on c.oid = e.tableoid where e.id >= 100;
  assert r = 'events_2024q1,events_2024q3,events_other', 'new rows routed to q1, q3, default; got ' || r;

  -- UPDATE moving a row to another partition
  update events set created = '2024-05-01' where id = 100;
  select c.relname into r from events e join pg_class c on c.oid = e.tableoid where e.id = 100;
  assert r = 'events_2024q2', 'row moved by UPDATE to q2, got ' || r;
  assert (select count(*) from events where id = 100) = 1, 'moved row exists exactly once';

  -- missing partition (list without default)
  begin
    insert into regions values (99, 'jp', 1);
    raise exception 'insert into a list partitioned table without a matching partition succeeded';
  exception when check_violation then null; end;
  -- moving a row out of every partition
  begin
    update regions set region = 'jp' where id = 1;
    raise exception 'UPDATE moved a row out of all partitions';
  exception when check_violation then null; end;

  -- unique key includes the partition key: same id elsewhere is fine, same (id, created) is not
  insert into events (id, created) values (2, '2024-08-01');
  begin
    insert into events (id, created) values (2, '2024-03-31');
    raise exception 'duplicate (id, created) accepted';
  exception when unique_violation then null; end;

  -- hash routing for new keys continues to agree with where existing keys live
  insert into sessions (id, token) values (41, 'new'), (42, 'new');
  assert (select count(*) from sessions) = 42, 'sessions grew by 2';
  assert (select count(*) from sessions s join pg_class c on c.oid = s.tableoid where c.relname = 'sessions_p0') > 0, 'hash partition p0 populated';
  begin
    insert into sessions_p0 select i, 'x' from generate_series(100, 400) as s (i);
    raise exception 'direct insert of rows violating a hash partition constraint succeeded';
  exception when check_violation then null; end;

  -- multi-column range routing
  insert into readings values (1, 50, 99);
  assert (select c.relname from readings r join pg_class c on c.oid = r.tableoid where r.value = 99) = 'readings_b', 'readings (1,50) routed to readings_b';
  begin
    insert into readings values (2, 50, 99);   -- (2, 50) is past every partition
    raise exception 'readings (2,50) has no partition but was accepted';
  exception when check_violation then null; end;
end $$;
rollback;

begin;
set local search_path to ts_core_partitioning, public, extensions;
do $$
begin
  -- ATTACH must be refused while the default partition holds rows in that range
  create table events_2025 (like events including defaults including constraints);
  begin
    alter table events attach partition events_2025 for values from ('2025-01-01') to ('2026-01-01');
    raise exception 'ATTACH succeeded although the default partition holds a row for that range (row 9)';
  exception when check_violation then null; end;
  -- after moving the conflicting row out, attaching works and routing follows
  delete from events where created >= '2025-01-01' and created < '2026-01-01';
  alter table events attach partition events_2025 for values from ('2025-01-01') to ('2026-01-01');
  insert into events (id, created) values (200, '2025-06-01');
  assert (select c.relname from events e join pg_class c on c.oid = e.tableoid where e.id = 200) = 'events_2025', 'row routed to the newly attached partition';
  -- detach/reattach leaves the data
  alter table events detach partition events_2024q2;
  assert (select count(*) from events where created >= '2024-04-01' and created < '2024-07-01') = 0, 'detached partition no longer visible through parent';
  assert (select count(*) from events_2024q2) = 3, 'detached partition keeps its 3 rows (2 populated + id 1 on 2024-05-05)';
end $$;
rollback;
