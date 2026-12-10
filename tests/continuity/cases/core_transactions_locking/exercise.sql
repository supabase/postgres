-- core_transactions_locking exercise: single-session transaction semantics.
-- Uses only session-private temp tables and per-backend advisory lock keys
-- (class = pg_backend_pid()), so concurrent copies cannot interfere. Cross-
-- session behavior (SKIP LOCKED, NOWAIT, serialization failures) needs a second
-- connection and is not covered here. Regions that deliberately fail run with
-- ON_ERROR_STOP off and are checked by assertions afterwards.
select pg_backend_pid() as pid \gset

create temp table sp (id int primary key);

-- savepoints: rollback to / release, and recovery after a failed statement
begin;
insert into sp values (1);
savepoint a;
insert into sp values (2);
savepoint b;
insert into sp values (3);
rollback to savepoint b;
do $$ begin
  assert (select string_agg(id::text, ',' order by id) from sp) = '1,2', 'after rollback to b rows should be 1,2';
end $$;
rollback to savepoint a;
do $$ begin
  assert (select string_agg(id::text, ',' order by id) from sp) = '1', 'after rollback to a rows should be 1';
end $$;
insert into sp values (2);
release savepoint a;
savepoint c;
\set ON_ERROR_STOP off
insert into sp values (2);   -- duplicate key: aborts the transaction until rolled back to c
\set ON_ERROR_STOP on
rollback to savepoint c;
insert into sp values (4);
commit;
do $$ begin
  assert (select string_agg(id::text, ',' order by id) from sp) = '1,2,4',
    'committed rows after savepoint recovery should be 1,2,4, got ' || (select string_agg(id::text, ',' order by id) from sp);
end $$;

-- transaction ids: stable within a transaction (including through a
-- sub-transaction), different between transactions
begin;
do $$ begin
  assert pg_current_xact_id_if_assigned() is null, 'a fresh transaction should have no xid yet';
end $$;
insert into sp values (10);
select pg_current_xact_id()::text as x1 \gset
savepoint s1;
insert into sp values (11);
select pg_current_xact_id()::text as x2 \gset
rollback to savepoint s1;
select pg_current_xact_id()::text as x3 \gset
commit;
insert into sp values (12);
select pg_current_xact_id()::text as x4 \gset
select format($f$do $d$ begin
  assert %L = %L and %L = %L, 'xact id changed within one transaction';
  assert %L <> %L, 'two separate transactions share an xact id';
  assert (select string_agg(id::text, ',' order by id) from sp) = '1,2,4,10,12', 'rows after xid section (rolled-back sub-transaction insert must be gone)';
end $d$$f$, :'x1', :'x2', :'x2', :'x3', :'x1', :'x4') \gexec

-- DO-block exception handlers are sub-transactions
do $$
declare n bigint;
begin
  begin
    insert into sp values (20);
    insert into sp values (1);   -- duplicate: unique_violation
    raise exception 'not reached';
  exception when unique_violation then
    null;
  end;
  select count(*) into n from sp where id = 20;
  assert n = 0, 'insert before the caught error should have been rolled back with the sub-transaction, found ' || n;
  begin
    insert into sp values (21);
    raise exception 'custom' using errcode = 'P0001';
  exception when raise_exception then
    null;
  end;
  assert (select count(*) from sp where id = 21) = 0, 'rolled-back insert 21 survived';
end $$;

-- set local / set_config(local) scope to the transaction; plain set lasts the session
select current_setting('work_mem') as wm0 \gset
begin;
set local work_mem = '7MB';
set local statement_timeout = '12s';
do $$ begin
  assert current_setting('work_mem') = '7MB', 'set local not applied inside the transaction';
  assert current_setting('statement_timeout') = '12s', 'set local statement_timeout not applied';
end $$;
savepoint x;
set local work_mem = '9MB';
rollback to savepoint x;
do $$ begin
  assert current_setting('work_mem') = '7MB', 'rollback to savepoint should restore the earlier set local, got ' || current_setting('work_mem');
end $$;
commit;
do $$ begin
  assert current_setting('work_mem') <> '7MB' and current_setting('work_mem') <> '9MB', 'set local leaked past commit';
  assert current_setting('statement_timeout') <> '12s', 'set local statement_timeout leaked past commit';
end $$;
begin;
do $$ begin perform set_config('work_mem', '6MB', true); end $$;
rollback;
do $$ begin assert current_setting('work_mem') <> '6MB', 'set_config(local) leaked past rollback'; end $$;
-- a plain set inside a rolled back transaction is undone too
begin;
set work_mem = '5MB';
rollback;
do $$ begin assert current_setting('work_mem') <> '5MB', 'plain set survived rollback'; end $$;

-- timeouts: a tiny statement_timeout cancels pg_sleep with SQLSTATE 57014
set statement_timeout = '30ms';
do $$
begin
  perform pg_sleep(5);
  raise exception 'statement_timeout did not fire';
exception when query_canceled then
  null;
end $$;
reset statement_timeout;
set lock_timeout = '1500ms';
do $$ begin assert current_setting('lock_timeout') = '1500ms', 'lock_timeout round trip: ' || current_setting('lock_timeout'); end $$;
reset lock_timeout;

-- read-only transactions refuse DDL and writes to ordinary tables (25006); temp tables are exempt in PostgreSQL
begin;
set transaction read only;
do $$
begin
  assert current_setting('transaction_read_only') = 'on', 'transaction_read_only should be on';
  begin
    execute format('create schema tsx_core_transactions_locking_%s', pg_backend_pid());
    raise exception 'DDL accepted in a read only transaction';
  exception when read_only_sql_transaction then
    null;
  end;
  assert (select count(*) from sp) = 5, 'reads must work in a read only transaction';
end $$;
rollback;
do $$ begin assert current_setting('transaction_read_only') = 'off', 'read only mode leaked past the transaction'; end $$;

-- isolation levels: set before the first query; refused afterwards
begin isolation level repeatable read;
do $$ begin assert current_setting('transaction_isolation') = 'repeatable read', 'isolation level: ' || current_setting('transaction_isolation'); end $$;
select count(*) from sp \gset
do $$
begin
  begin
    set transaction isolation level serializable;
    raise exception 'changing isolation level after a query must fail';
  exception when invalid_transaction_state then
    null;
  end;
end $$;
rollback;
begin isolation level serializable read only deferrable;
do $$ begin
  assert current_setting('transaction_isolation') = 'serializable', 'serializable level expected';
  assert (select count(*) from sp) = 5, 'serializable read only read failed';
end $$;
commit;

-- advisory locks: session-level are reentrant and stack; xact-level end with the transaction
do $$
declare k2 int := 4242; k1 int := pg_backend_pid();
begin
  assert pg_try_advisory_lock(k1, k2), 'first session advisory lock';
  assert pg_try_advisory_lock(k1, k2), 'session advisory lock is reentrant for the same session';
  assert (select count(*) from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and classid = k1::oid and objid = k2::oid and granted) = 1,
    'one pg_locks row per held advisory lock key';
  assert pg_advisory_unlock(k1, k2), 'first unlock';
  assert exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and classid = k1::oid and objid = k2::oid),
    'lock must still be held after one of two unlocks';
  assert pg_advisory_unlock(k1, k2), 'second unlock';
  assert not exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and classid = k1::oid and objid = k2::oid), 'lock still held after both unlocks';
  assert not pg_advisory_unlock(k1, k2), 'unlocking a lock not held must return false';
end $$;
begin;
select pg_advisory_xact_lock(:pid, 7), pg_try_advisory_xact_lock(:pid, 8);
do $$ begin
  assert (select count(*) from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and classid = pg_backend_pid()::oid) = 2, 'two xact advisory locks held in the transaction';
end $$;
commit;
do $$ begin
  assert not exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid()), 'xact advisory locks must be released at commit';
end $$;
-- bigint key form, released by pg_advisory_unlock_all
select pg_advisory_lock(900000000000 + :pid);
do $$ begin
  assert (select count(*) from pg_locks where locktype = 'advisory' and pid = pg_backend_pid()) = 1, 'bigint advisory lock held';
end $$;
select pg_advisory_unlock_all();
do $$ begin
  assert not exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid()), 'pg_advisory_unlock_all left locks behind';
end $$;

-- deferred constraints are checked at commit
create temp table parent (id int primary key);
create temp table child (id int primary key, pid int references parent (id) deferrable initially deferred);
create temp table u (id int, n int, constraint u_n unique (n) deferrable initially deferred);

begin;
insert into child values (1, 100);           -- parent does not exist yet
insert into parent values (100);             -- satisfied before commit
commit;
do $$ begin assert (select count(*) from child) = 1, 'deferred FK: row should commit once parent exists'; end $$;

begin;
insert into child values (2, 999);           -- never satisfied
\set ON_ERROR_STOP off
commit;                                      -- fails with 23503 and rolls back
\set ON_ERROR_STOP on
do $$ begin assert (select count(*) from child) = 1, 'deferred FK violation must abort the commit; child has ' || (select count(*) from child) || ' rows'; end $$;

begin;
insert into child values (3, 998);
do $$
begin
  set constraints all immediate;
  raise exception 'SET CONSTRAINTS IMMEDIATE should have raised the pending violation';
exception when foreign_key_violation then
  null;
end $$;
rollback;

-- deferrable unique allows a transient duplicate (swap) inside a transaction
insert into u values (1, 1), (2, 2);
begin;
update u set n = case n when 1 then 2 else 1 end;
commit;
do $$ begin assert (select string_agg(id || ':' || n, ',' order by id) from u) = '1:2,2:1', 'swap of deferrable unique values'; end $$;

drop table sp, child, parent, u;
