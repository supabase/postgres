-- core_triggers_functions setup: server-side logic a customer builds and that
-- must survive every transition: SQL/plpgsql/BEGIN ATOMIC functions, a procedure,
-- a custom aggregate, operator and cast, row/statement triggers (BEFORE/AFTER,
-- WHEN, transition tables, TRUNCATE guard), a deferred constraint trigger,
-- trigger enable states, SECURITY DEFINER functions (pinned and unpinned
-- search_path) with a hostile same-named object in public, and comments.
-- No rows (populate.sql adds them).
create schema ts_core_triggers_functions;
set search_path to ts_core_triggers_functions, public, extensions;

create table accounts_t (
  id            int primary key,
  name          text not null,
  balance       numeric(10, 2) not null default 0,
  updated_count int not null default 0
);
create table audit_log (
  id     int generated always as identity primary key,
  tbl    text not null,
  op     text not null,
  detail text not null
);
create table items (
  id  int primary key,
  cat text not null,
  qty int not null
);
create table secrets (id int primary key, v int not null);

-- composite type + cast
create type temp as (deg numeric);
create table temps (id int primary key, t temp not null);

-- plain functions ------------------------------------------------------------
create function fn_add(a int, b int default 10) returns int
  language sql immutable strict as $$ select a + b $$;

create function fn_fib(n int) returns bigint language plpgsql immutable as $$
declare a bigint := 0; b bigint := 1; t bigint;
begin
  for i in 1..n loop t := a + b; a := b; b := t; end loop;
  return a;
end $$;

create function fn_words(s text) returns table (pos int, word text)
  language sql immutable as $$
  select ord::int, w from unnest(string_to_array(s, ' ')) with ordinality as t (w, ord)
$$;

-- SQL-standard body with an aliased UPDATE target (pg_get_functiondef text changes
-- across minors; the behavior must not)
create function fn_bump(acct int, amt numeric) returns void
  language sql
  begin atomic
    update accounts_t a set balance = a.balance + amt where a.id = acct;
  end;

-- procedure with an INOUT parameter
create procedure proc_transfer(from_id int, to_id int, amt numeric, inout from_balance numeric default null)
  language plpgsql as $$
begin
  if amt <= 0 then raise exception 'amount must be positive' using errcode = '22023'; end if;
  update accounts_t set balance = balance - amt where id = from_id returning balance into from_balance;
  update accounts_t set balance = balance + amt where id = to_id;
end $$;

-- custom aggregate: product
create function mul_sfunc(state numeric, v numeric) returns numeric
  language sql immutable parallel safe as $$ select state * v $$;
create aggregate product (numeric) (sfunc = mul_sfunc, stype = numeric, initcond = '1', combinefunc = mul_sfunc, parallel = safe);

-- custom operator (built-in selectivity estimators only) and cast
create function ci_equal(text, text) returns boolean
  language sql immutable strict as $$ select lower($1) = lower($2) $$;
create operator =~= (leftarg = text, rightarg = text, function = ci_equal,
                     commutator = =~=, restrict = eqsel, join = eqjoinsel);
create function temp_from_text(text) returns temp
  language sql immutable strict as $$ select row($1::numeric)::temp $$;
create cast (text as temp) with function temp_from_text(text) as assignment;

-- trigger functions -----------------------------------------------------------
create function trg_accounts_before() returns trigger language plpgsql as $$
begin
  new.name := lower(new.name);
  if tg_op = 'UPDATE' then new.updated_count := old.updated_count + 1; end if;
  return new;
end $$;
create function trg_accounts_audit() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    insert into audit_log (tbl, op, detail) values (tg_table_name, tg_op, new.name || ':' || new.balance);
  elsif tg_op = 'UPDATE' then
    insert into audit_log (tbl, op, detail) values (tg_table_name, tg_op, old.balance || '->' || new.balance);
  else
    insert into audit_log (tbl, op, detail) values (tg_table_name, tg_op, old.name);
  end if;
  return null;
end $$;
create function trg_never() returns trigger language plpgsql as $$
begin raise exception 'trg_never must stay disabled'; end $$;
create function trg_no_truncate() returns trigger language plpgsql as $$
begin raise exception 'truncate of % is not allowed', tg_table_name using errcode = '42501'; end $$;

create function trg_items_ins() returns trigger language plpgsql as $$
begin
  insert into audit_log (tbl, op, detail)
    select 'items', 'INSERT', 'n=' || count(*) || ' sum=' || coalesce(sum(qty), 0) from new_rows;
  return null;
end $$;
create function trg_items_upd() returns trigger language plpgsql as $$
begin
  insert into audit_log (tbl, op, detail)
    select 'items', 'UPDATE', 'n=' || (select count(*) from new_rows) || ' delta='
           || ((select coalesce(sum(qty), 0) from new_rows) - (select coalesce(sum(qty), 0) from old_rows));
  return null;
end $$;
create function trg_items_del() returns trigger language plpgsql as $$
begin
  insert into audit_log (tbl, op, detail)
    select 'items', 'DELETE', 'n=' || count(*) || ' sum=' || coalesce(sum(qty), 0) from old_rows;
  return null;
end $$;
create function trg_items_cap() returns trigger language plpgsql as $$
begin
  if (select sum(qty) from items where cat = new.cat) > 100 then
    raise exception 'category % is over its cap of 100', new.cat using errcode = '23514';
  end if;
  return null;
end $$;

-- triggers ---------------------------------------------------------------------
create trigger accounts_a_before before insert or update on accounts_t
  for each row execute function trg_accounts_before();
create trigger accounts_audit_ins after insert on accounts_t
  for each row execute function trg_accounts_audit();
create trigger accounts_audit_upd after update on accounts_t
  for each row when (old.balance is distinct from new.balance) execute function trg_accounts_audit();
create trigger accounts_audit_del after delete on accounts_t
  for each row execute function trg_accounts_audit();
create trigger accounts_no_truncate before truncate on accounts_t
  for each statement execute function trg_no_truncate();
create trigger accounts_never before update on accounts_t
  for each row execute function trg_never();
alter table accounts_t disable trigger accounts_never;
alter table accounts_t enable always trigger accounts_audit_del;

create trigger items_ins after insert on items
  referencing new table as new_rows for each statement execute function trg_items_ins();
create trigger items_upd after update on items
  referencing old table as old_rows new table as new_rows for each statement execute function trg_items_upd();
create trigger items_del after delete on items
  referencing old table as old_rows for each statement execute function trg_items_del();
create constraint trigger items_cat_cap after insert or update on items
  deferrable initially deferred for each row execute function trg_items_cap();

-- SECURITY DEFINER ---------------------------------------------------------------
create function tf_scale(x int) returns int language sql immutable as $$ select x * 2 $$;

-- pinned search_path (pg_temp last), calls tf_scale() and reads a table nobody else can read
create function fn_secret_total() returns int
  language sql stable security definer set search_path = ts_core_triggers_functions, pg_temp as $$
  select tf_scale(coalesce(sum(v), 0)::int) from secrets
$$;
-- NOT pinned: resolves tf_scale() via the caller's search_path
create function fn_unpinned_scale(x int) returns int
  language plpgsql security definer as $$
begin return tf_scale(x); end $$;

-- hostile same-named function in public
create function public.tf_scale(x int) returns int language sql immutable as $$ select -1 $$;

revoke all on function fn_secret_total(), fn_unpinned_scale(int) from public;
grant usage on schema ts_core_triggers_functions to authenticated;
grant execute on function fn_secret_total(), fn_unpinned_scale(int) to authenticated;

-- comments -------------------------------------------------------------------------
comment on schema ts_core_triggers_functions is 'ts: triggers and functions';
comment on table accounts_t is 'customer accounts';
comment on column accounts_t.balance is 'current balance, 2dp';
comment on function fn_add(int, int) is 'adds two ints';
comment on procedure proc_transfer(int, int, numeric, numeric) is 'moves money';
comment on aggregate product (numeric) is 'multiplies a column';
comment on operator =~= (text, text) is 'case-insensitive equality';
comment on type temp is 'temperature';
comment on trigger accounts_a_before on accounts_t is 'normalizes name';
comment on constraint accounts_t_pkey on accounts_t is 'account identity';
comment on function fn_secret_total() is 'definer; pinned search_path';
