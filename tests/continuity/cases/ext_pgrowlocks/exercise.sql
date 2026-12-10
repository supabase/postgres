-- ext_pgrowlocks exercise: row locks this session holds appear in pgrowlocks
-- with the right mode, and disappear when the transaction ends. One
-- rolled-back transaction on a run-scoped table, so concurrent runs and other
-- sessions are unaffected. (Locks held by other sessions are not asserted.)
create schema if not exists extensions;
create extension if not exists pgrowlocks with schema extensions;
set search_path = public, extensions;

begin;
select format('create table tsx_ext_pgrowlocks_%s (id int primary key)', pg_backend_pid()) \gexec
select format('insert into tsx_ext_pgrowlocks_%s select generate_series(1, 5)', pg_backend_pid()) \gexec
-- one lock of each strength on rows 1..4; row 5 stays unlocked
select format('select id from tsx_ext_pgrowlocks_%s where id = 1 for update', pg_backend_pid()) \gexec
select format('select id from tsx_ext_pgrowlocks_%s where id = 2 for no key update', pg_backend_pid()) \gexec
select format('select id from tsx_ext_pgrowlocks_%s where id = 3 for share', pg_backend_pid()) \gexec
select format('select id from tsx_ext_pgrowlocks_%s where id = 4 for key share', pg_backend_pid()) \gexec

do $$
declare
  t text := 'tsx_ext_pgrowlocks_' || pg_backend_pid();
  got text;
begin
  assert (select count(*) from pgrowlocks(t)) = 4, 'four locked rows, got ' || (select count(*) from pgrowlocks(t));
  execute format('select string_agg(t.id || '':'' || r.modes::text, '','' order by t.id)
                    from pgrowlocks(%L) r join %I t on t.ctid = r.locked_row', t, t) into got;
  assert got = '1:{"For Update"},2:{"For No Key Update"},3:{"For Share"},4:{"For Key Share"}',
    'lock modes by row, got ' || coalesce(got, 'null');
  assert (select bool_and(not multi) from pgrowlocks(t)), 'single-locker rows are not multixacts';
  assert (select bool_and(pids = array[pg_backend_pid()]) from pgrowlocks(t)), 'the locker pid is this backend';
  assert (select count(*) from pgrowlocks(t) where locker = pg_current_xact_id()::xid) = 4,
    'each lock is owned by this transaction';
end $$;
rollback;

-- no lock survives the transaction
begin;
select format('create table tsx_ext_pgrowlocks_%s (id int)', pg_backend_pid()) \gexec
select format('insert into tsx_ext_pgrowlocks_%s values (1)', pg_backend_pid()) \gexec
do $$
begin
  assert (select count(*) from pgrowlocks('tsx_ext_pgrowlocks_' || pg_backend_pid())) = 0, 'no locks held, no rows';
end $$;
rollback;
