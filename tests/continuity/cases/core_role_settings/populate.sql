-- core_role_settings populate: role-level, role-in-database and database-level
-- settings for a customer role/database. Real, inert GUCs are used on purpose:
-- postgres cannot ALTER ROLE/DATABASE SET a custom placeholder GUC (see report).
alter role ts_core_role_settings_r set work_mem = '7MB';
alter role ts_core_role_settings_r set lock_timeout = '11s';
-- snapshot the platform roles' current role-level settings (customers tune these,
-- so verify compares against this rather than hard-coded values). Roles missing on
-- this node get null. on conflict do nothing keeps the original snapshot on re-run.
insert into ts_core_role_settings.snap (rolname, setconfig)
select n.rolname,
       (select array(select unnest(s.setconfig) order by 1) from pg_db_role_setting s
         where s.setrole = r.oid and s.setdatabase = 0)
  from unnest(array['anon', 'authenticated', 'authenticator', 'postgres', 'supabase_read_only_user']) as n(rolname)
  left join pg_roles r on r.rolname = n.rolname
on conflict (rolname) do nothing;
-- remember any existing database-level idle_session_timeout, to restore in teardown.
-- The '@database' row is ALWAYS written (setconfig null = no prior value) so teardown can
-- tell "populate ran" from "populate never ran" and leave the database setting alone.
insert into ts_core_role_settings.snap (rolname, setconfig)
select '@database',
       nullif((select array(select c from pg_db_role_setting s, unnest(s.setconfig) c
                             where s.setrole = 0 and s.setdatabase = (select oid from pg_database where datname = current_database())
                               and c like 'idle_session_timeout=%')), '{}')
on conflict (rolname) do nothing;
do $$
begin
  execute format('alter role ts_core_role_settings_r in database %I set work_mem = ''9MB''', current_database());
  execute format('alter database %I set idle_session_timeout = ''7d''', current_database());
end $$;
