-- ext_wal2json exercise: logical decoding with wal2json through a TEMPORARY
-- slot (session-scoped: it vanishes with the connection, so it can never leak
-- retained WAL). Run-scoped schema/table/slot carry the backend pid; the
-- add-tables option limits decoding to our own table because wal2json decodes
-- every change in the database. LSNs, xids and timestamps are never asserted.
-- No explicit transaction block: slot creation waits for in-flight
-- transactions, and DML must happen after the slot exists.
select pg_backend_pid() as pid \gset
select 'tsx_ext_wal2json_' || :pid as s, 'tsx_ext_wal2json_' || :pid || '.t' as tbl \gset

create schema :"s";
create table :"s".t (id int primary key, name text, price numeric(8,2), tags text[], ok boolean);

select slot_name from pg_create_logical_replication_slot(:'s', 'wal2json', true) \gset

-- three separate transactions, plus one rolled back (must not be decoded)
insert into :"s".t values (1, 'apple', 1.50, '{a,b}', true), (2, 'pear', null, null, false);
update :"s".t set name = 'green apple', price = 2.25 where id = 1;
delete from :"s".t where id = 2;
begin;
insert into :"s".t values (99, 'ghost', 0, null, null);
rollback;

-- peek (does not consume) in format 1 and 2, then consume
create temp table w1 as
  select row_number() over () as n, data::jsonb as j
  from pg_logical_slot_peek_changes(:'s', null, null, 'format-version', '1', 'add-tables', :'tbl');
create temp table w2 as
  select row_number() over () as n, data::jsonb as j
  from pg_logical_slot_peek_changes(:'s', null, null, 'format-version', '2', 'add-tables', :'tbl',
                                    'include-types', 'true', 'include-pk', 'true');
create temp table wc as
  select count(*) as n
  from pg_logical_slot_get_changes(:'s', null, null, 'format-version', '1', 'add-tables', :'tbl');
create temp table wafter as
  select count(*) filter (where jsonb_array_length(data::jsonb -> 'change') > 0) as n
  from pg_logical_slot_get_changes(:'s', null, null, 'format-version', '1', 'add-tables', :'tbl');

select set_config('tsx.s', :'s', false) \gset

do $$
declare
  s text := current_setting('tsx.s');
  c jsonb;
  cnt bigint;
begin
  -- format 1: one JSON document per committed transaction, in commit order
  select count(*) into cnt from w1 where jsonb_array_length(j -> 'change') > 0;
  assert cnt = 3, 'format 1 decoded ' || cnt || ' non-empty transactions, expected 3 (rolled-back insert must be invisible)';

  c := (select j from w1 where j -> 'change' -> 0 ->> 'kind' = 'insert');
  assert jsonb_array_length(c -> 'change') = 2, 'format 1 insert txn should carry 2 changes';
  assert c -> 'change' -> 0 ->> 'schema' = s and c -> 'change' -> 0 ->> 'table' = 't', 'insert schema/table: ' || (c -> 'change' -> 0);
  assert c -> 'change' -> 0 -> 'columnnames' = '["id","name","price","tags","ok"]'::jsonb, 'column names: ' || (c -> 'change' -> 0 -> 'columnnames');
  assert c -> 'change' -> 0 -> 'columntypes' = '["integer","text","numeric(8,2)","text[]","boolean"]'::jsonb,
    'column types: ' || (c -> 'change' -> 0 -> 'columntypes');
  assert c -> 'change' -> 0 -> 'columnvalues' = '[1,"apple",1.50,"{a,b}",true]'::jsonb, 'row 1 values: ' || (c -> 'change' -> 0 -> 'columnvalues');
  assert c -> 'change' -> 1 -> 'columnvalues' = '[2,"pear",null,null,false]'::jsonb, 'row 2 values (nulls): ' || (c -> 'change' -> 1 -> 'columnvalues');

  c := (select j from w1 where j -> 'change' -> 0 ->> 'kind' = 'update');
  assert c -> 'change' -> 0 -> 'oldkeys' -> 'keynames' = '["id"]'::jsonb and c -> 'change' -> 0 -> 'oldkeys' -> 'keyvalues' = '[1]'::jsonb,
    'update oldkeys: ' || (c -> 'change' -> 0 -> 'oldkeys');
  assert c -> 'change' -> 0 -> 'columnvalues' = '[1,"green apple",2.25,"{a,b}",true]'::jsonb, 'update new values: ' || (c -> 'change' -> 0 -> 'columnvalues');

  c := (select j from w1 where j -> 'change' -> 0 ->> 'kind' = 'delete');
  assert c -> 'change' -> 0 -> 'oldkeys' -> 'keyvalues' = '[2]'::jsonb, 'delete oldkeys: ' || (c -> 'change' -> 0 -> 'oldkeys');

  -- format 2: one JSON document per change; B/C frame each transaction
  assert (select count(*) from w2 where j ->> 'action' = 'I') = 2, 'format 2 insert count';
  assert (select count(*) from w2 where j ->> 'action' = 'U') = 1, 'format 2 update count';
  assert (select count(*) from w2 where j ->> 'action' = 'D') = 1, 'format 2 delete count';
  assert (select string_agg(j ->> 'action', '' order by n) from w2 where j ->> 'action' in ('I', 'U', 'D')) = 'IIUD',
    'format 2 action order should be IIUD';
  c := (select j from w2 where j ->> 'action' = 'I' order by n limit 1);
  assert c ->> 'schema' = s and c ->> 'table' = 't', 'format 2 schema/table';
  assert c -> 'columns' -> 1 = '{"name":"name","type":"text","value":"apple"}'::jsonb, 'format 2 column: ' || (c -> 'columns' -> 1);
  assert c -> 'pk' -> 0 ->> 'name' = 'id', 'format 2 include-pk: ' || coalesce(c ->> 'pk', 'NULL');
  c := (select j from w2 where j ->> 'action' = 'U');
  assert c -> 'identity' -> 0 = '{"name":"id","type":"integer","value":1}'::jsonb, 'format 2 update identity: ' || (c -> 'identity');
  assert c -> 'columns' -> 1 ->> 'value' = 'green apple', 'format 2 update new name';
  c := (select j from w2 where j ->> 'action' = 'D');
  assert c -> 'identity' -> 0 ->> 'value' = '2', 'format 2 delete identity: ' || (c -> 'identity');

  -- peek did not consume; get did, and a second get returns nothing for our table
  assert (select n from wc) > 0, 'get_changes after peek returned nothing';
  assert (select n from wafter) = 0, 'slot returned changes again after they were consumed: ' || (select n from wafter);
end $$;

select pg_drop_replication_slot(:'s');
drop schema :"s" cascade;
