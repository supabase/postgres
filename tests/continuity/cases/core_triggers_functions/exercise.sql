-- core_triggers_functions exercise: a customer creating server-side logic from
-- scratch as postgres (SQL/plpgsql function, procedure, aggregate, operator,
-- cast, trigger with a transition table, pinned SECURITY DEFINER) in a
-- per-backend schema. Rolled back; safe to run concurrently.
begin;
do $outer$
declare
  s text := 'tsx_core_triggers_functions_' || pg_backend_pid();
  b int;
begin
  execute format('create schema %I', s);
  perform set_config('search_path', s || ', public, extensions', true);

  create table t (id int primary key, v int not null);
  create table log (msg text);
  create type pt as (x int);
  create function sq_acc(state bigint, v int) returns bigint language sql immutable as 'select state + v::bigint * v';
  create aggregate sum_sq (int) (sfunc = sq_acc, stype = bigint, initcond = '0');
  create function near(int, int) returns boolean language sql immutable as 'select abs($1 - $2) <= 1';
  create operator ~~~ (leftarg = int, rightarg = int, function = near, commutator = ~~~, restrict = eqsel, join = eqjoinsel);
  create function pt_from_int(int) returns pt language sql immutable as 'select row($1)::pt';
  create cast (int as pt) with function pt_from_int(int) as implicit;
  create function log_rows() returns trigger language plpgsql as $f$
  begin insert into log select 'n=' || count(*) from new_rows; return null; end $f$;
  create trigger t_ins after insert on t referencing new table as new_rows for each statement execute function log_rows();
  create procedure bump(inout total int) language plpgsql as $p$
  begin update t set v = v + 1; select sum(v) into total from t; end $p$;
  create function total_v() returns int language sql stable security definer
    set search_path = pg_catalog, pg_temp as 'select 0';   -- pinned: must not see our schema

  insert into t values (1, 10), (2, 20), (3, 30);
  assert (select msg from log) = 'n=3', 'statement trigger with a transition table fired once';
  assert (select sum_sq(v) from t) = 1400, 'new aggregate';
  assert 5 ~~~ 6 and not (5 ~~~ 8), 'new operator';
  assert (select count(*) from t where v ~~~ 21) = 1, 'new operator in WHERE';
  assert (7::pt).x = 7, 'new cast int -> pt';
  b := null;
  call bump(b);
  assert b = 63, 'procedure INOUT, got ' || coalesce(b::text, 'null');
  assert total_v() = 0, 'pinned SECURITY DEFINER function ignores caller schema';
  assert (select proconfig::text from pg_proc where oid = 'total_v()'::regprocedure) = '{"search_path=pg_catalog, pg_temp"}', 'pinned search_path recorded';
end $outer$;
rollback;
