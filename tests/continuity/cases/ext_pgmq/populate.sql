-- ext_pgmq populate: five messages in queue ts_ext_pgmq_q ({"n": 1}..{"n": 5},
-- message ids 1..5), then message 1 is read with a 30 day visibility timeout
-- (hidden, read_ct 1), message 2 is deleted, message 3 is archived. Messages
-- 4 and 5 are untouched.
do $$
declare
  i int;
begin
  for i in 1 .. 5 loop
    perform pgmq.send('ts_ext_pgmq_q', jsonb_build_object('n', i));
  end loop;
  perform pgmq.read('ts_ext_pgmq_q', 30 * 24 * 3600, 1);   -- hides message 1
  perform pgmq.delete('ts_ext_pgmq_q', 2::bigint);
  perform pgmq.archive('ts_ext_pgmq_q', 3::bigint);
end $$;
