-- ext_plpgsql_check exercise: self-contained checks in a per-backend schema
-- (rolled back): a trigger function checked against a table, a function with
-- a default argument, and the column layout of plpgsql_check_function_tb.
select not exists (select 1 from pg_extension where extname = 'plpgsql_check') as need_ext \gset
\if :need_ext
  create schema if not exists extensions;
  create extension if not exists plpgsql_check with schema extensions;
\endif
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'plpgsql_check' \gset

begin;
select 'tsx_ext_plpgsql_check_' || pg_backend_pid() as sch \gset
create schema :"sch";
set local search_path = :"sch", :psch, public;

create table t (id int primary key, v text);
create function trg() returns trigger language plpgsql as $$
begin
  new.v := upper(new.v);
  new.nosuch := 1;
  return new;
end $$;
create function ok_trg() returns trigger language plpgsql as $$
begin
  new.v := upper(new.v);
  return new;
end $$;
create function with_param_default(a int, b int default 2) returns int language plpgsql as $$
begin
  return a + b;
end $$;

do $$
declare
  n int;
  r record;
  cols text;
begin
  -- output columns of plpgsql_check_function_tb are part of its contract
  select string_agg(argname, ',' order by ord) into cols
    from pg_proc p, unnest(p.proargnames, p.proargmodes) with ordinality as u(argname, argmode, ord)
   where p.oid = (select oid from pg_proc where proname = 'plpgsql_check_function_tb'
                    and pronamespace = (select extnamespace from pg_extension where extname = 'plpgsql_check')
                    and proargtypes[0] = 'text'::regtype)
     and argmode = 't';
  assert cols = 'functionid,lineno,statement,sqlstate,message,detail,hint,level,position,query,context',
         'plpgsql_check_function_tb output columns, got ' || coalesce(cols, 'null');

  -- trigger functions need the relation argument
  select count(*) into n from plpgsql_check_function_tb('ok_trg()', 't');
  assert n = 0, 'ok_trg has no findings, got ' || n;
  select * into r from plpgsql_check_function_tb('trg()', 't');
  assert r.level = 'error' and r.sqlstate = '42703', 'trg finding level/sqlstate, got ' || coalesce(r.level, 'null') || '/' || coalesce(r.sqlstate, 'null');
  assert r.message like 'record "new" has no field "nosuch"%', 'trg message, got ' || r.message;
  assert r.lineno = 4, 'trg lineno, got ' || r.lineno;

  -- default arguments, a passing function
  select count(*) into n from plpgsql_check_function_tb('with_param_default(int,int)');
  assert n = 0, 'function with a default argument has no findings, got ' || n;
end $$;
rollback;
