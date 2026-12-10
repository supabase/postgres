-- ext_pgmq setup: the extension and one queue (DDL only: no messages yet,
-- populate.sql sends them). The extension version is chosen by the driver.
create extension if not exists pgmq;

do $$
begin
  if not exists (select 1 from pgmq.meta where queue_name = 'ts_ext_pgmq_q') then
    perform pgmq.create('ts_ext_pgmq_q');
  end if;
end $$;
