-- ext_pg_cron verify: read-only; the job scheduled by populate must read back
-- through cron.job exactly. Expected answers are literals.
-- Deliberate follow-up, not covered here: a "beat keeps ticking" check (an
-- active job actually fires after a transition) needs ~60-100 s of waiting.
begin transaction read only;

do $$
declare
  j cron.job%rowtype;
begin
  assert (select count(*) from pg_extension where extname = 'pg_cron') = 1, 'pg_cron is installed';

  assert (select count(*) from cron.job where jobname like 'ts\_ext\_pg\_cron%') = 1,
         format('expected 1 case job, found %s', (select count(*) from cron.job where jobname like 'ts\_ext\_pg\_cron%'));

  select * into strict j from cron.job where jobname = 'ts_ext_pg_cron_job';
  assert j.schedule = '17 3 * * 2', format('schedule was %L', j.schedule);
  assert j.command = $c$select 'ts_ext_pg_cron'$c$, format('command was %L', j.command);
  assert j.database = current_database(), format('database was %L, expected %L', j.database, current_database());
  assert j.username = 'postgres', format('username was %L', j.username);
  assert j.active = false, format('active was %s, expected false', j.active);
  assert j.jobid is not null, 'jobid present';

  -- the API surface is still there (callable ones all write, so only look them up)
  assert to_regprocedure('cron.schedule(text,text,text)') is not null, 'cron.schedule(text,text,text) exists';
  assert to_regprocedure('cron.unschedule(bigint)') is not null, 'cron.unschedule(bigint) exists';
  assert to_regprocedure('cron.unschedule(text)') is not null, 'cron.unschedule(text) exists';
  assert to_regprocedure('cron.alter_job(bigint,text,text,text,text,boolean)') is not null, 'cron.alter_job exists';
  assert to_regclass('cron.job_run_details') is not null, 'cron.job_run_details exists';
end $$;

commit;
