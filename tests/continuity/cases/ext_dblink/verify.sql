-- ext_dblink verify: the loopback connection still works and sees the
-- populated rows (committed data, seen from a second session), and the
-- after-create privilege lockdown on dblink_connect_u is intact.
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

begin transaction read only;
set local search_path = ts_ext_dblink, extensions, public;
select set_config('ts.lbc', :'lbc', true) \gset
do $$
declare
  conns text[];
  fn text;
begin
  -- one-shot connection string form
  assert (select count(*) from dblink(current_setting('ts.lbc'), 'select id from ts_ext_dblink.ledger') as t(id int)) = 3,
    'dblink(connstr, sql) sees 3 populated rows';
  assert (select sum(balance) from dblink(current_setting('ts.lbc'), 'select balance from ts_ext_dblink.ledger') as t(balance numeric)) = 150.50,
    'dblink sums populated balances';
  assert (select array_agg(account order by id) from dblink(current_setting('ts.lbc'),
            'select id, account from ts_ext_dblink.ledger') as t(id int, account text)) = '{alice,bob,carol}',
    'dblink returns accounts';

  -- named persistent connection
  assert dblink_connect('ts_ext_dblink_c', current_setting('ts.lbc')) = 'OK', 'dblink_connect OK';
  assert dblink_get_connections() @> array['ts_ext_dblink_c'], 'connection listed';
  assert (select account from dblink('ts_ext_dblink_c', 'select account from ts_ext_dblink.ledger where id = 2') as t(account text)) = 'bob',
    'named connection query';
  assert (select count(*) from dblink_get_pkey('ts_ext_dblink.ledger')) = 1,
    'dblink_get_pkey sees the primary key column';
  assert dblink_disconnect('ts_ext_dblink_c') = 'OK', 'dblink_disconnect OK';

  -- supautils after-create script revokes dblink_connect_u (passwordless connect) from non-supabase_admin
  assert not has_function_privilege('postgres', 'dblink_connect_u(text)', 'execute'), 'postgres cannot execute dblink_connect_u(text)';
  assert not has_function_privilege('postgres', 'dblink_connect_u(text,text)', 'execute'), 'postgres cannot execute dblink_connect_u(text,text)';
  begin
    perform dblink_connect_u('x', current_setting('ts.lbc'));
    assert false, 'dblink_connect_u should be denied';
  exception when insufficient_privilege then
    null;
  end;
end $$;
commit;
