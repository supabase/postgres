-- core_triggers_functions touch: fire the existing triggers/functions with new
-- writes and check each rule still bites, then roll back. (No sequences are
-- asserted: audit_log's identity advances, which is harmless.)
begin;
set local search_path to ts_core_triggers_functions, public, extensions;
do $$
declare
  n0 int;
  b numeric;
begin
  -- BEFORE trigger + AFTER triggers on accounts_t
  select count(*) into n0 from audit_log;
  insert into accounts_t (id, name, balance) values (3, 'CAROL', 10);
  assert (select name from accounts_t where id = 3) = 'carol', 'BEFORE INSERT trigger lowercases';
  assert (select detail from audit_log order by id desc limit 1) = 'carol:10.00', 'AFTER INSERT trigger audited';
  update accounts_t set name = 'Caro' where id = 3;
  assert (select count(*) from audit_log) = n0 + 1, 'WHEN (balance changed) trigger stays quiet on a name-only update';
  assert (select name || updated_count from accounts_t where id = 3) = 'caro1', 'BEFORE UPDATE trigger counted the update';
  update accounts_t set balance = balance * 2 where id = 3;
  assert (select detail from audit_log order by id desc limit 1) = '10.00->20.00', 'WHEN trigger fired on a balance change';
  -- the disabled trigger would have raised on any of the updates above
  delete from accounts_t where id = 3;
  assert (select op || '/' || detail from audit_log order by id desc limit 1) = 'DELETE/caro', 'DELETE trigger (ENABLE ALWAYS) audited';

  -- TRUNCATE guard
  begin
    truncate accounts_t;
    raise exception 'TRUNCATE trigger did not block the truncate';
  exception when insufficient_privilege then null; end;

  -- procedure and BEGIN ATOMIC function on existing rows
  call proc_transfer(2, 1, 10, b);
  assert b = 70.00, 'transfer INOUT result, got ' || coalesce(b::text, 'null');
  begin
    call proc_transfer(1, 2, 0, b);
    raise exception 'proc_transfer accepted a zero amount';
  exception when invalid_parameter_value then null; end;
  perform fn_bump(1, 1);
  assert (select balance from accounts_t where id = 1) = 86.00, 'procedure (+10) and BEGIN ATOMIC function (+1) applied to 75';

  -- statement-level triggers with transition tables: ONE audit row per statement
  select count(*) into n0 from audit_log;
  update items set qty = qty + 5;
  assert (select count(*) from audit_log) = n0 + 1, 'one audit row for a two-row UPDATE statement';
  assert (select detail from audit_log order by id desc limit 1) = 'n=2 delta=10', 'transition tables saw both rows';
  insert into items values (10, 'z', 1), (11, 'z', 2), (12, 'z', 3);
  assert (select detail from audit_log order by id desc limit 1) = 'n=3 sum=6', 'INSERT transition table';
  delete from items where cat = 'z';
  assert (select detail from audit_log order by id desc limit 1) = 'n=3 sum=6', 'DELETE transition table';
  update items set qty = qty where false;
  assert (select count(*) from audit_log where tbl = 'items' and detail = 'n=0 delta=0') = 1, 'statement trigger fires even when no rows match';

  -- deferred constraint trigger: violation surfaces only when checked
  insert into items values (20, 'cap', 60), (21, 'cap', 60);
  begin
    set constraints items_cat_cap immediate;
    raise exception 'constraint trigger did not reject a category over its cap';
  exception when check_violation then null; end;
  set constraints items_cat_cap deferred;
  delete from items where cat = 'cap';
  set constraints items_cat_cap immediate;
  set constraints items_cat_cap deferred;

  -- operator / aggregate / cast / definer on live data
  assert (select count(*) from accounts_t where name =~= 'ALICE') = 1, 'custom operator over table data';
  assert (select product(balance) from accounts_t) = 86.00 * 70.00, 'custom aggregate over table data';
  insert into temps values (3, '100'::text);
  assert (select sum((t).deg) from temps) = 118.5, 'cast-written composite values';
  insert into secrets values (3, 100);
  assert fn_secret_total() = 242, 'definer function sees new data, 2 * (10 + 11 + 100)';
end $$;
rollback;
