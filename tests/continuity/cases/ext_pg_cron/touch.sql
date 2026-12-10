-- ext_pg_cron touch: write through the populated job and the cron API, assert
-- the effects through cron.job, then roll back so verify.sql still passes.
begin;
do $$
declare
  id bigint;
  id2 bigint;
begin
  select jobid into strict id from cron.job where jobname = 'ts_ext_pg_cron_job';

  perform cron.alter_job(id, schedule := '5 4 * * *', command := 'select 2');
  assert (select schedule from cron.job where jobid = id) = '5 4 * * *', 'alter_job changed the schedule';
  assert (select command from cron.job where jobid = id) = 'select 2', 'alter_job changed the command';
  assert (select active from cron.job where jobid = id) = false, 'alter_job left the job inactive';

  id2 := cron.schedule('ts_ext_pg_cron_touch', '30 5 * * *', 'select 3');
  assert (select count(*) from cron.job where jobname like 'ts\_ext\_pg\_cron%') = 2, 'second job visible';
  assert (select username from cron.job where jobid = id2) = 'postgres', 'new job owned by postgres';
  assert (select active from cron.job where jobid = id2), 'new job is active by default';

  assert cron.unschedule('ts_ext_pg_cron_touch'), 'unschedule by name returned true';
  assert (select count(*) from cron.job where jobname = 'ts_ext_pg_cron_touch') = 0, 'second job gone';

  assert cron.unschedule(id), 'unschedule by id returned true';
  assert (select count(*) from cron.job where jobname like 'ts\_ext\_pg\_cron%') = 0, 'old job gone';
end $$;
rollback;
