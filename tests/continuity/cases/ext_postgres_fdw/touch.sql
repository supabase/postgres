-- ext_postgres_fdw touch: write through the foreign table (insert / update /
-- delete, constraint errors from the remote side), then roll back so verify
-- still passes. One transaction = one remote transaction, so reads through
-- the foreign table see the uncommitted changes.
-- Guard: loopback needs a password (non-superuser); without PGPASSWORD, report n/a.
\getenv lb_pw PGPASSWORD
\if :{?lb_pw} \else \set lb_pw '' \endif
select (:'lb_pw' = '') as lb_nopw,
       to_regnamespace('ts_ext_postgres_fdw') is not null as lb_present \gset
\if :lb_nopw
  \if :lb_present
    do $$ begin raise exception 'continuity: ext_postgres_fdw: case objects exist but PGPASSWORD is not set (loopback needs it)'; end $$;
  \endif
  \echo continuity: ext_postgres_fdw not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
begin;
set local search_path = ts_ext_postgres_fdw, extensions, public;
do $$
declare
  got text;
begin
  insert into orders_ft (id, cust, amount, note) values (6, 'umbrella', 9.99, 'via fdw');
  assert (select count(*) from orders_ft) = 6, 'insert through the foreign table is visible';
  assert (select cust from orders_ft where id = 6) = 'umbrella', 'remapped column written to remote customer';

  update orders_ft set amount = amount + 1 where id = 6 returning cust into got;
  assert got = 'umbrella', 'update ... returning through the foreign table, got ' || coalesce(got, 'null');
  assert (select amount from orders_ft where id = 6) = 10.99, 'update through the foreign table applied';

  delete from orders_ft where id in (1, 6);
  assert (select count(*) from orders_ft) = 4, 'delete through the foreign table applied';

  -- remote-side constraint violation surfaces as the remote sqlstate
  begin
    insert into orders_ft (id, cust, amount) values (2, 'dup', 1);
    assert false, 'duplicate remote primary key should fail';
  exception when unique_violation then
    null;
  end;
  begin
    insert into orders_ft (id, cust, amount) values (7, null, 1);
    assert false, 'null in remote not-null column should fail';
  exception when not_null_violation then
    null;
  end;
end $$;
rollback;
