-- ext_dblink touch: write through the populated table over a second
-- connection. dblink_exec commits per statement unless wrapped in an explicit
-- remote transaction, so every write sits between begin and rollback.
-- Loopback target for the connection the SERVER makes to itself. Defaults to the
-- address and port the server answers on (inet_server_addr/port: inside the
-- container that is its own IP and 5432, not the published client port).
-- Not 127.0.0.1/localhost: pg_hba trusts those, and a non-superuser is refused
-- a connection that never asked for a password. Overrides: CONTINUITY_LOOPBACK_HOST,
-- CONTINUITY_LOOPBACK_PORT. The password comes from PGPASSWORD.
\getenv lb_host CONTINUITY_LOOPBACK_HOST
\getenv lb_port CONTINUITY_LOOPBACK_PORT
\getenv lb_pw PGPASSWORD
\if :{?lb_host} \else \set lb_host '' \endif
\if :{?lb_port} \else \set lb_port '' \endif
\if :{?lb_pw} \else \set lb_pw '' \endif
select coalesce(nullif(:'lb_host', ''), host(inet_server_addr()), 'localhost') as lbh,
       coalesce(nullif(:'lb_port', ''), inet_server_port()::text) as lbp,
       current_database() as lbd, current_user as lbu,
       (:'lb_pw' = '') as lb_nopw,
       to_regnamespace('ts_ext_dblink') is not null as lb_present \gset
\if :lb_nopw
  \if :lb_present
    do $$ begin raise exception 'continuity: ext_dblink: case objects exist but PGPASSWORD is not set (loopback needs it)'; end $$;
  \endif
  \echo continuity: ext_dblink not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif

-- libpq connection string for dblink; each value single-quoted, with \ and ' escaped
select string_agg(k || '=''' || regexp_replace(v, '([\\''])', '\\\1', 'g') || '''', ' ' order by o) as lbc
  from (values (1, 'host', :'lbh'), (2, 'port', :'lbp'), (3, 'dbname', :'lbd'),
               (4, 'user', :'lbu'), (5, 'password', :'lb_pw')) t(o, k, v) \gset

select set_config('ts.lbc', :'lbc', false) \gset
do $$
declare
  got text;
begin
  perform dblink_connect('ts_ext_dblink_t', current_setting('ts.lbc'));
  assert dblink_exec('ts_ext_dblink_t', 'begin') = 'BEGIN', 'remote begin';

  assert dblink_exec('ts_ext_dblink_t', 'insert into ts_ext_dblink.ledger values (4, ''dave'', 12.00)') = 'INSERT 0 1',
    'remote insert status';
  assert dblink_exec('ts_ext_dblink_t', 'update ts_ext_dblink.ledger set balance = balance + 1 where id in (1, 4)') = 'UPDATE 2',
    'remote update status';
  assert (select balance from dblink('ts_ext_dblink_t', 'select balance from ts_ext_dblink.ledger where id = 4') as t(balance numeric)) = 13.00,
    'remote session sees its own insert+update';
  -- the local session (separate transaction) does not see uncommitted remote changes
  assert (select count(*) from ts_ext_dblink.ledger) = 3, 'uncommitted remote insert invisible locally';
  assert dblink_exec('ts_ext_dblink_t', 'delete from ts_ext_dblink.ledger where id = 3') = 'DELETE 1', 'remote delete status';

  -- remote error: unique violation comes back with the remote sqlstate
  begin
    perform dblink_exec('ts_ext_dblink_t', 'insert into ts_ext_dblink.ledger values (1, ''dup'', 1)');
    assert false, 'duplicate primary key should fail';
  exception when unique_violation then
    null;
  end;

  assert dblink_exec('ts_ext_dblink_t', 'rollback') = 'ROLLBACK', 'remote rollback';
  assert (select count(*) from dblink('ts_ext_dblink_t', 'select 1 from ts_ext_dblink.ledger') as t(x int)) = 3,
    'rows restored after remote rollback';
  perform dblink_disconnect('ts_ext_dblink_t');
end $$;
