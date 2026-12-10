-- core_triggers_functions populate: every row below is written through the
-- triggers, so audit_log is the record of which triggers fired, in what order.
set search_path to ts_core_triggers_functions, public, extensions;

insert into accounts_t (id, name, balance) values (1, 'ALICE', 100), (2, 'Bob', 50);
do $$
declare b numeric;
begin
  call proc_transfer(1, 2, 30, b);
  assert b = 70.00, 'proc_transfer returned the new balance through INOUT, got ' || coalesce(b::text, 'null');
end $$;
-- changes name only: BEFORE trigger fires (updated_count), the WHEN audit trigger must not
update accounts_t set name = 'Robert' where id = 2;
select fn_bump(1, 5);

insert into items values (1, 'a', 10), (2, 'a', 20), (3, 'b', 5);
update items set qty = qty + 1 where cat = 'a';
delete from items where id = 3;

insert into secrets values (1, 10), (2, 11);
insert into temps values (1, '21.5'::text), (2, '-3'::text);
