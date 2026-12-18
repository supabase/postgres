-- ext_pg_cron exercise: schedule, alter and unschedule a job of its own;
-- uses nothing from setup/populate. Rolled back, so the worker never sees it;
-- safe to run concurrently (job name carries the backend pid).
begin;
do $$
declare
  n text := 'tsx_ext_pg_cron_' || pg_backend_pid();
  id bigint;
begin
  id := cron.schedule(n, '*/5 * * * *', 'select 1');
  assert (select count(*) from cron.job where jobname = n) = 1, 'job visible after schedule';
  assert (select schedule from cron.job where jobid = id) = '*/5 * * * *', 'schedule stored';
  assert (select database from cron.job where jobid = id) = current_database(), 'database defaults to current';

  perform cron.alter_job(id, schedule := '1 2 3 4 5', active := false);
  assert (select schedule from cron.job where jobid = id) = '1 2 3 4 5', 'schedule altered';
  assert (select active from cron.job where jobid = id) = false, 'job deactivated';

  assert cron.unschedule(n), 'unschedule returned true';
  assert (select count(*) from cron.job where jobname = n) = 0, 'job gone after unschedule';
end $$;
rollback;
