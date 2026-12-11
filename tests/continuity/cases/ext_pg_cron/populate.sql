-- ext_pg_cron populate: one named job with a fixed schedule and command,
-- then deactivated so the cron worker can never run it during tests.
select cron.schedule('ts_ext_pg_cron_job', '17 3 * * 2', $$select 'ts_ext_pg_cron'$$) as jobid \gset
select cron.alter_job(:jobid, active := false);
