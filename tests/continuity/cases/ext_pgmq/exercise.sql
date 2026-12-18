-- ext_pgmq exercise: self-contained use of pgmq on a queue of its own; uses
-- nothing from setup/populate. One transaction, rolled back, so the queue
-- never exists for anyone else; the name carries the backend pid, so copies
-- may run concurrently.
begin;
do $$
declare
  q text := 'tsx_ext_pgmq_' || pg_backend_pid();
  got record;
  id1 bigint;
begin
  perform pgmq.create(q);
  assert exists (select 1 from pgmq.list_queues() where queue_name = q), 'the new queue is listed';

  id1 := pgmq.send(q, '{"hello": "world"}');
  select msg_id, read_ct, message into got from pgmq.read(q, 30, 1);
  assert got.message = '{"hello": "world"}', format('read returns the message sent; got %s', got.message);
  assert got.msg_id = id1 and got.read_ct = 1, format('read marks the message read once; got %s', got.read_ct);
  assert (select count(*) from pgmq.read(q, 30, 1)) = 0, 'a read message is hidden from the next read';

  assert (select count(*) from pgmq.send_batch(q, array['{"n": 1}', '{"n": 2}', '{"n": 3}']::jsonb[])) = 3,
         'send_batch sends three messages';
  assert (select message from pgmq.pop(q)) = '{"n": 1}', 'pop returns the oldest visible message';
  assert (select queue_length from pgmq.metrics(q)) = 3, 'metrics sees the remaining messages';

  perform pgmq.set_vt(q, id1, 0);
  assert (select message from pgmq.read(q, 30, 1)) = '{"hello": "world"}', 'set_vt makes a message visible again';
  assert pgmq.archive(q, id1), 'archive succeeds';
  assert pgmq.delete(q, id1) is not true, 'an archived message is no longer in the queue';

  assert pgmq.drop_queue(q), 'the queue can be dropped';
  assert not exists (select 1 from pgmq.list_queues() where queue_name = q), 'the dropped queue is not listed';
end $$;

-- drop_queue on a queue whose tables were detached from the extension, as the
-- logical backup/restore process does. An ALTER EXTENSION UPDATE once lost the
-- drop_queue override, and the upstream version fails on detached queues.
-- If an assertion fails the transaction is never committed, so nothing leaks.
do $$
declare
  q text := 'tsx_ext_pgmq_' || pg_backend_pid() || '_d';
begin
  perform pgmq.create(q);
  perform pgmq.send(q, '{"detached": true}');
  execute format('alter extension pgmq drop table pgmq.%I', 'q_' || q);
  execute format('alter extension pgmq drop table pgmq.%I', 'a_' || q);
  execute format('alter extension pgmq drop sequence pgmq.%I', 'q_' || q || '_msg_id_seq');

  assert pgmq.drop_queue(q), 'drop_queue succeeds for a queue detached from the extension';
  assert not exists (select 1 from pgmq.list_queues() where queue_name = q), 'the detached queue is no longer listed';
  assert not exists (select 1 from pgmq.meta where queue_name = q), 'the detached queue is gone from pgmq.meta';
  assert to_regclass(format('pgmq.%I', 'q_' || q)) is null, 'the detached queue table is dropped';
  assert to_regclass(format('pgmq.%I', 'a_' || q)) is null, 'the detached archive table is dropped';
  assert to_regclass(format('pgmq.%I', 'q_' || q || '_msg_id_seq')) is null, 'the detached msg_id sequence is dropped';
end $$;
rollback;
