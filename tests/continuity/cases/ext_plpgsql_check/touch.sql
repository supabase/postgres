-- ext_plpgsql_check touch: the functions still work against the populated
-- table, and replacing one in place changes what the checker reports. Rolled
-- back so verify.sql still passes.
begin;
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'plpgsql_check' \gset
set local search_path = :psch, public;
do $$
declare
  n int;
begin
  insert into ts_ext_plpgsql_check.items values (3, 30);
  assert ts_ext_plpgsql_check.good(3) = 30, 'good() sees the new row';

  -- repair the broken function: the finding disappears (no stale analysis)
  create or replace function ts_ext_plpgsql_check.bad_column(p_id int) returns int language plpgsql as $f$
  declare v int;
  begin
    select qty into v from ts_ext_plpgsql_check.items where id = p_id;
    return v;
  end $f$;
  select count(*) into n from plpgsql_check_function_tb('ts_ext_plpgsql_check.bad_column(int)');
  assert n = 0, 'repaired function has no findings, got ' || n;
  assert ts_ext_plpgsql_check.bad_column(3) = 30, 'repaired function works';

  -- break the clean one: a finding appears
  create or replace function ts_ext_plpgsql_check.good(p_id int) returns int language plpgsql as $f$
  begin
    return (select qty2 from ts_ext_plpgsql_check.items where id = p_id);
  end $f$;
  assert (select message from plpgsql_check_function_tb('ts_ext_plpgsql_check.good(int)')) = 'column "qty2" does not exist',
         'newly broken function is flagged';
end $$;
rollback;
