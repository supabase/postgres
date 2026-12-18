-- ext_pg_cron teardown: unschedule every job this case (or its exercise) made.
-- Safe to run twice and when the extension is absent. Never drops the extension.
do $$
declare
  n text;
begin
  if to_regclass('cron.job') is not null then
    for n in select jobname from cron.job
             where jobname like 'ts\_ext\_pg\_cron%' or jobname like 'tsx\_ext\_pg\_cron%'
    loop
      perform cron.unschedule(n);
    end loop;
  end if;
end $$;
