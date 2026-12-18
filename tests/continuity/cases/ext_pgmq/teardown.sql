-- ext_pgmq teardown: drops the case's queues through pgmq's own API (also any
-- left-over run-scoped ones). Never drops the extension. Safe to run twice and
-- when the extension or queues do not exist. After it, verify.sql must fail.
do $$
declare
  r record;
begin
  if to_regclass('pgmq.meta') is not null then
    for r in select queue_name from pgmq.meta
              where queue_name = 'ts_ext_pgmq_q' or queue_name like 'tsx\_ext\_pgmq\_%' loop
      perform pgmq.drop_queue(r.queue_name);
    end loop;
  end if;
end $$;
