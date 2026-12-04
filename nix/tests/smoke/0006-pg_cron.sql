-- pg_cron job scheduled by the customer role (`postgres`)
--
-- Deliberately NOT wrapped in a transaction: the pg_cron launcher and job
-- workers only see committed data, so the job must be committed to fire.

set session authorization postgres;

-- Created as `postgres` too. This file does not use a transaction, so it drops pgtap again at the end.
create extension pgtap with schema extensions;

select plan(7);

-- Created as `postgres`, as a customer would (supautils privileged extension).
create extension pg_cron;

create table public.smoke_pg_cron_marker (id bigserial primary key, ran_by text default current_user);

select ok(
  cron.schedule(
    'smoke_pg_cron_job',
    '1 seconds',
    $$insert into public.smoke_pg_cron_marker default values$$
  ) is not null,
  'postgres can schedule a pg_cron job'
);

select is(
  (select username from cron.job where jobname = 'smoke_pg_cron_job'),
  'postgres',
  'the scheduled job belongs to postgres'
);

-- Wait (up to ~30s) for the job to run and its run record to be finalised.
do $$
declare
  i int := 0;
begin
  while i < 120 and not (
    exists (select 1 from public.smoke_pg_cron_marker)
    and exists (
      select 1 from cron.job_run_details d join cron.job j using (jobid)
      where j.jobname = 'smoke_pg_cron_job' and d.status in ('succeeded', 'failed')
    )
  ) loop
    perform pg_sleep(0.25);
    i := i + 1;
  end loop;
end;
$$;

select ok(
  (select count(*) from public.smoke_pg_cron_marker) >= 1,
  'the scheduled job ran and inserted a row'
);

select is(
  (select ran_by from public.smoke_pg_cron_marker order by id limit 1),
  'postgres',
  'the job ran as postgres'
);

select ok(
  exists (
    select 1 from cron.job_run_details d join cron.job j using (jobid)
    where j.jobname = 'smoke_pg_cron_job' and d.status = 'succeeded'
  ),
  'cron.job_run_details records a succeeded run, visible to postgres'
);

select ok(
  cron.unschedule('smoke_pg_cron_job'),
  'postgres can unschedule its job'
);

select is(
  (select count(*) from cron.job where jobname = 'smoke_pg_cron_job'),
  0::bigint,
  'the job is gone after unschedule'
);

select * from finish();

-- Unscheduling (asserted above) already stopped the job.
-- Drop what this file committed, so the next test starts from a clean project.
drop table public.smoke_pg_cron_marker;
drop extension pg_cron;
drop extension pgtap;
reset session authorization;
