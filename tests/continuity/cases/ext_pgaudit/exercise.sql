-- ext_pgaudit exercise: pgaudit is preloaded and its session settings are
-- usable by postgres. Audit records go to the server log, which SQL cannot
-- read, so this asserts what is observable: settings accept and round-trip,
-- invalid values are rejected, and DDL/DML run cleanly with audit classes
-- turned on. (Not tested: log contents; pgaudit.log_parameter and
-- pgaudit.log_parameter_max_size, which postgres may not set on these images;
-- `create extension pgaudit`, whose event triggers would fire on every other
-- session's DDL; the preload check, covered by core_preload_libs.)
begin;
do $$
declare
  c text;
  classes text[] := array['ddl', 'write', 'read', 'role', 'function', 'misc', 'all', 'none',
                          'ddl, write', 'all, -misc'];
begin
  foreach c in array classes loop
    execute format('set local pgaudit.log = %L', c);
    assert replace(current_setting('pgaudit.log'), ' ', '') = replace(c, ' ', ''),
      format('pgaudit.log = %s reads back as %s', c, current_setting('pgaudit.log'));
  end loop;

  set local pgaudit.role = 'postgres';
  assert current_setting('pgaudit.role') = 'postgres', 'pgaudit.role round trip';
  set local pgaudit.role = '';
  set local pgaudit.log_relation = on;
  assert current_setting('pgaudit.log_relation') = 'on', 'pgaudit.log_relation round trip';
  set local pgaudit.log_relation = off;
  set local pgaudit.log_catalog = off;
  assert current_setting('pgaudit.log_catalog') = 'off', 'pgaudit.log_catalog round trip';
  set local pgaudit.log_statement_once = on;
  assert current_setting('pgaudit.log_statement_once') = 'on', 'pgaudit.log_statement_once round trip';

  begin
    set local pgaudit.log = 'bogus';
    raise exception 'pgaudit.log = bogus must be rejected';
  exception when invalid_parameter_value then null;
  end;
  assert current_setting('pgaudit.log') = 'all, -misc', 'a rejected value leaves the setting unchanged';
end $$;

-- statements of the audited classes execute normally
set local pgaudit.log = 'ddl, write, role, function, misc';
select format('create table tsx_ext_pgaudit_%s (id int primary key, v text)', pg_backend_pid()) \gexec
select format('create index on tsx_ext_pgaudit_%s (v)', pg_backend_pid()) \gexec
select format('insert into tsx_ext_pgaudit_%s select i, ''v'' || i from generate_series(1, 10) i', pg_backend_pid()) \gexec
select format('update tsx_ext_pgaudit_%s set v = v || ''!'' where id <= 5', pg_backend_pid()) \gexec
select format('delete from tsx_ext_pgaudit_%s where id > 8', pg_backend_pid()) \gexec
select format('alter table tsx_ext_pgaudit_%s add column w int default 7', pg_backend_pid()) \gexec
set local pgaudit.log = 'all';
set local pgaudit.log_relation = on;
do $$
declare t text := 'tsx_ext_pgaudit_' || pg_backend_pid(); n int; w int;
begin
  execute format('select count(*), min(w) from %I', t) into n, w;
  assert n = 8 and w = 7, format('rows after audited DML: expected 8 rows and w=7, got %s rows, w=%s', n, w);
end $$;
rollback;

-- session-level (non-local) settings survive a transaction and can be reset
set pgaudit.log = 'ddl';
begin; commit;
do $$ begin assert current_setting('pgaudit.log') = 'ddl', 'session setting survives a transaction'; end $$;
reset pgaudit.log;
do $$ begin assert current_setting('pgaudit.log') = 'none', 'reset returns pgaudit.log to its default none, got ' || current_setting('pgaudit.log'); end $$;
