-- ext_pgmq verify: read-only; fails unless populate's queue is intact.
-- Reads the queue tables directly: pgmq.read would move visibility timeouts.
-- Visibility is judged relative to enqueued_at, so the answers do not change
-- when the 30 day timeout on message 1 expires.
begin transaction read only;

do $$
declare
  ids bigint[];
  m record;
begin
  select array_agg(msg_id order by msg_id) into ids from pgmq.q_ts_ext_pgmq_q;
  assert ids = '{1,4,5}', format('queue should hold messages 1, 4, 5; got %s', ids);
  assert (select jsonb_agg(message order by msg_id) from pgmq.q_ts_ext_pgmq_q)
         = '[{"n": 1}, {"n": 4}, {"n": 5}]', 'message payloads are unchanged';

  -- message 1: read once, hidden for about 30 days from when it was enqueued
  assert (select read_ct from pgmq.q_ts_ext_pgmq_q where msg_id = 1) = 1, 'message 1 was read once';
  assert (select vt - enqueued_at between interval '29 days' and interval '31 days'
            from pgmq.q_ts_ext_pgmq_q where msg_id = 1),
         format('message 1 has a 30 day visibility timeout; got %s',
                (select vt - enqueued_at from pgmq.q_ts_ext_pgmq_q where msg_id = 1));

  -- messages 4 and 5: never read, visible from the moment they were sent
  assert (select count(*) from pgmq.q_ts_ext_pgmq_q
           where msg_id in (4, 5) and read_ct = 0 and vt - enqueued_at < interval '1 hour') = 2,
         'messages 4 and 5 are unread and visible';

  -- the archive holds message 3 only, with its payload and read count
  select array_agg(msg_id order by msg_id) into ids from pgmq.a_ts_ext_pgmq_q;
  assert ids = '{3}', format('archive should hold message 3; got %s', ids);
  select message, read_ct into m from pgmq.a_ts_ext_pgmq_q where msg_id = 3;
  assert m.message = '{"n": 3}', format('archived payload; got %s', m.message);
  assert m.read_ct = 0, format('archived message was never read; read_ct %s', m.read_ct);

  -- the archived row kept its timeline: enqueued before it was archived
  assert (select archived_at >= enqueued_at from pgmq.a_ts_ext_pgmq_q where msg_id = 3),
         'archived message was archived after it was enqueued';

  -- nothing lost or duplicated: 1, 3, 4, 5 survive (2 was deleted), each in exactly one place
  assert (select count(*) from pgmq.q_ts_ext_pgmq_q q join pgmq.a_ts_ext_pgmq_q a using (msg_id)) = 0,
         'no message is both live and archived';
  assert (select count(*) from pgmq.q_ts_ext_pgmq_q) + (select count(*) from pgmq.a_ts_ext_pgmq_q) = 4,
         'live + archived messages should be 4 (message 2 was deleted)';

  -- the queue is registered as a plain (logged, unpartitioned) queue
  select * into m from pgmq.meta where queue_name = 'ts_ext_pgmq_q';
  assert m.queue_name is not null and not m.is_partitioned and not m.is_unlogged,
         format('queue should be registered as plain; got %s', m);

  -- the read-only API sees the queue. total_messages and queue_visible_length
  -- are not asserted: the first derives from the id sequence (not stable across
  -- crash recovery), the second flips when message 1's 30 day timeout expires.
  assert (select count(*) from pgmq.list_queues() where queue_name = 'ts_ext_pgmq_q') = 1, 'list_queues sees the queue';
  assert (select queue_length from pgmq.metrics('ts_ext_pgmq_q')) = 3,
         format('metrics queue_length; got %s', (select queue_length from pgmq.metrics('ts_ext_pgmq_q')));

  -- drop_queue(text) keeps its pinned search_path (an extension update once reset it)
  assert (select proconfig is not null and exists (select 1 from unnest(proconfig) c where c like 'search_path=%')
            from pg_proc where oid = 'pgmq.drop_queue(text)'::regprocedure),
         format('pgmq.drop_queue(text) should have a search_path setting; proconfig %s',
                (select proconfig from pg_proc where oid = 'pgmq.drop_queue(text)'::regprocedure));
end $$;

commit;
