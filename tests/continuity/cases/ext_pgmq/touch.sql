-- ext_pgmq touch: writes through the queue populate made, asserts effects,
-- then rolls back so verify.sql still passes.
begin;
do $$
declare
  got record;
  expect_id bigint;
begin
  perform pgmq.send('ts_ext_pgmq_q', '{"n": 6}');
  assert (select count(*) from pgmq.q_ts_ext_pgmq_q) = 4, 'the old queue accepts a new message';

  -- message 1 is hidden (until its 30 day timeout passes), so the first
  -- visible message is 4
  select case when vt > clock_timestamp() then 4 else 1 end into expect_id
    from pgmq.q_ts_ext_pgmq_q where msg_id = 1;
  select msg_id, message into got from pgmq.read('ts_ext_pgmq_q', 30, 1);
  assert got.msg_id = expect_id, format('reading the old queue returns message %s; got %s', expect_id, got.msg_id);

  perform pgmq.archive('ts_ext_pgmq_q', got.msg_id);
  assert (select count(*) from pgmq.a_ts_ext_pgmq_q) = 2, 'an old message can be archived';
  assert (select count(*) from pgmq.q_ts_ext_pgmq_q) = 3, 'the archived message left the queue';
  assert pgmq.delete('ts_ext_pgmq_q', 5::bigint), 'an old message can be deleted';
  assert (select count(*) from pgmq.q_ts_ext_pgmq_q) = 2, 'the deleted message left the queue';

  assert pgmq.drop_queue('ts_ext_pgmq_q'), 'the old queue can be dropped';
  assert to_regclass('pgmq.q_ts_ext_pgmq_q') is null, 'the dropped queue has no table';
end $$;
rollback;
