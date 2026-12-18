-- core_triggers_functions verify: read-only. Data written through triggers,
-- every function kind still computes, trigger/enable-state/comment metadata is
-- intact, and SECURITY DEFINER keeps resolving names through its pinned
-- search_path even though a hostile public.tf_scale exists.
begin transaction read only;
set local search_path to ts_core_triggers_functions, public, extensions;

-- data produced by triggers
do $$
begin
  assert (select array_agg(id || ':' || name || ':' || balance || ':' || updated_count order by id) from accounts_t)
         = '{1:alice:75.00:2,2:robert:80.00:2}', 'BEFORE trigger lowercased names and counted updates; procedure + SQL function moved money, got '
           || (select array_agg(id || ':' || name || ':' || balance || ':' || updated_count order by id)::text from accounts_t);
  assert (select array_agg(tbl || '/' || op || '/' || detail order by id) from audit_log)
         = array['accounts_t/INSERT/alice:100.00', 'accounts_t/INSERT/bob:50.00', 'accounts_t/UPDATE/100.00->70.00',
                 'accounts_t/UPDATE/50.00->80.00', 'accounts_t/UPDATE/70.00->75.00',
                 'items/INSERT/n=3 sum=35', 'items/UPDATE/n=2 delta=2', 'items/DELETE/n=1 sum=5'],
         'audit trail (row triggers, WHEN-filtered trigger, statement triggers with transition tables), got '
           || (select array_agg(tbl || '/' || op || '/' || detail order by id)::text from audit_log);
  assert (select array_agg(id || ':' || cat || ':' || qty order by id) from items) = '{1:a:11,2:a:21}', 'items rows';
end $$;

-- functions, aggregate, operator, cast
do $$
begin
  assert fn_add(1, 2) = 3 and fn_add(5) = 15, 'sql function with default argument';
  assert fn_add(null, 1) is null, 'STRICT sql function returns null on null';
  assert fn_fib(10) = 55 and fn_fib(50) = 12586269025, 'plpgsql function';
  assert (select string_agg(pos || '=' || word, ',' order by pos) from fn_words('a bc def')) = '1=a,2=bc,3=def', 'table-returning function';
  assert (select product(x) from (values (2::numeric), (3), (4)) v (x)) = 24, 'custom aggregate';
  assert (select product(x) from (select 1::numeric as x where false) v) = 1, 'custom aggregate over zero rows returns initcond';
  assert (select product(x) from (values (null::numeric), (5), (2)) v (x)) is null, 'custom aggregate without STRICT propagates NULL state';
  assert 'MiXeD' =~= 'mixed' and not ('a' =~= 'b'), 'custom operator';
  assert (select count(*) from (values ('A'), ('b')) v (x) where x =~= 'a') = 1, 'custom operator in WHERE';
  assert (select oprcode::text from pg_operator where oid = 'ts_core_triggers_functions.=~=(text,text)'::regoperator) = 'ci_equal', 'operator procedure';
  assert (select oprrest::text from pg_operator where oid = 'ts_core_triggers_functions.=~=(text,text)'::regoperator) = 'eqsel', 'operator restriction estimator';
  assert (select (t).deg from temps where id = 1) = 21.5, 'composite column written through the assignment cast';
  assert ('7.25'::text::temp).deg = 7.25, 'explicit cast text -> temp';
  assert (select castcontext from pg_cast where castsource = 'text'::regtype and casttarget = 'temp'::regtype) = 'a', 'cast is ASSIGNMENT-only';
  assert (select prosecdef from pg_proc where oid = 'fn_secret_total()'::regprocedure), 'fn_secret_total is security definer';
  assert (select prokind from pg_proc where oid = 'proc_transfer(int,int,numeric,numeric)'::regprocedure) = 'p', 'proc_transfer is a procedure';
  assert (select count(*) from pg_proc where pronamespace = 'ts_core_triggers_functions'::regnamespace and proname = 'fn_bump' and prosqlbody is not null) = 1, 'fn_bump keeps its BEGIN ATOMIC body';
end $$;

-- trigger metadata
do $$
begin
  assert (select tgenabled from pg_trigger where tgrelid = 'accounts_t'::regclass and tgname = 'accounts_never') = 'D', 'accounts_never is still DISABLED';
  assert (select tgenabled from pg_trigger where tgrelid = 'accounts_t'::regclass and tgname = 'accounts_audit_del') = 'A', 'accounts_audit_del is still ENABLE ALWAYS';
  assert (select tgenabled from pg_trigger where tgrelid = 'accounts_t'::regclass and tgname = 'accounts_a_before') = 'O', 'accounts_a_before is ordinary enabled';
  assert (select tgconstraint <> 0 and tgdeferrable and tginitdeferred from pg_trigger where tgrelid = 'items'::regclass and tgname = 'items_cat_cap'),
         'items_cat_cap is a DEFERRABLE INITIALLY DEFERRED constraint trigger';
  assert (select tgoldtable || '/' || tgnewtable from pg_trigger where tgrelid = 'items'::regclass and tgname = 'items_upd') = 'old_rows/new_rows', 'transition table names on the UPDATE trigger';
  assert (select tgnewtable from pg_trigger where tgrelid = 'items'::regclass and tgname = 'items_ins') = 'new_rows' and (select tgoldtable is null from pg_trigger where tgrelid = 'items'::regclass and tgname = 'items_ins'),
         'INSERT trigger has only a new transition table';
  assert (select tgtype & 1 = 0 from pg_trigger where tgrelid = 'items'::regclass and tgname = 'items_ins'), 'items_ins is statement-level';
  assert (select tgtype & 1 = 1 from pg_trigger where tgrelid = 'accounts_t'::regclass and tgname = 'accounts_audit_upd'), 'accounts_audit_upd is row-level';
  assert (select tgqual is not null from pg_trigger where tgrelid = 'accounts_t'::regclass and tgname = 'accounts_audit_upd'), 'WHEN condition preserved';
  assert (select count(*) from pg_trigger where tgrelid = 'accounts_t'::regclass and not tgisinternal) = 6, 'accounts_t has 6 user triggers';
  assert (select count(*) from pg_trigger where tgrelid = 'items'::regclass and not tgisinternal) = 4, 'items has 4 user triggers';
  assert (select tgtype & 32 = 32 from pg_trigger where tgrelid = 'accounts_t'::regclass and tgname = 'accounts_no_truncate'), 'TRUNCATE trigger event preserved';
end $$;

-- comments
do $$
begin
  assert obj_description('ts_core_triggers_functions'::regnamespace, 'pg_namespace') = 'ts: triggers and functions', 'schema comment';
  assert obj_description('accounts_t'::regclass, 'pg_class') = 'customer accounts', 'table comment';
  assert col_description('accounts_t'::regclass, 3) = 'current balance, 2dp', 'column comment';
  assert obj_description('fn_add(int,int)'::regprocedure, 'pg_proc') = 'adds two ints', 'function comment';
  assert obj_description('proc_transfer(int,int,numeric,numeric)'::regprocedure, 'pg_proc') = 'moves money', 'procedure comment';
  assert obj_description('product(numeric)'::regprocedure, 'pg_proc') = 'multiplies a column', 'aggregate comment';
  assert obj_description('ts_core_triggers_functions.=~=(text,text)'::regoperator, 'pg_operator') = 'case-insensitive equality', 'operator comment';
  assert obj_description('temp'::regtype, 'pg_type') = 'temperature', 'type comment';
  assert (select description from pg_description d join pg_trigger t on t.oid = d.objoid where d.classoid = 'pg_trigger'::regclass and t.tgrelid = 'accounts_t'::regclass and t.tgname = 'accounts_a_before') = 'normalizes name', 'trigger comment';
  assert (select description from pg_description d join pg_constraint c on c.oid = d.objoid where d.classoid = 'pg_constraint'::regclass and c.conrelid = 'accounts_t'::regclass and c.conname = 'accounts_t_pkey') = 'account identity', 'constraint comment';
  assert obj_description('fn_secret_total()'::regprocedure, 'pg_proc') = 'definer; pinned search_path', 'definer function comment';
end $$;

-- SECURITY DEFINER and the hostile public.tf_scale (returns -1)
do $$
begin
  assert public.tf_scale(5) = -1 and ts_core_triggers_functions.tf_scale(5) = 10, 'both tf_scale functions exist and differ';
  assert (select proconfig from pg_proc where oid = 'fn_secret_total()'::regprocedure) = '{"search_path=ts_core_triggers_functions, pg_temp"}',
         'pinned search_path stored on the function, got ' || (select proconfig::text from pg_proc where oid = 'fn_secret_total()'::regprocedure);
  assert (select proconfig is null from pg_proc where oid = 'fn_unpinned_scale(int)'::regprocedure), 'unpinned function has no proconfig';
  assert fn_secret_total() = 42, 'owner: pinned definer function totals secrets (2 * 21)';
end $$;

set local role authenticated;
set local search_path to public, ts_core_triggers_functions;      -- hostile order: public first
do $$
declare
  ok boolean := false;
begin
  assert current_user = 'authenticated', 'running as authenticated';
  begin
    perform 1 from ts_core_triggers_functions.secrets;
  exception when insufficient_privilege then ok := true; end;
  assert ok, 'authenticated must not read the secrets table directly';
  assert ts_core_triggers_functions.fn_secret_total() = 42,
         'pinned definer function returns 42 for authenticated and ignores the hostile public.tf_scale (-1 would give -21)';
  assert ts_core_triggers_functions.fn_unpinned_scale(5) = -1,
         'unpinned definer function is hijacked by the caller-controlled public.tf_scale (documents why pinning matters)';
end $$;
reset role;

commit;
