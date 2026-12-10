-- core_constraints_sequences touch: writes through the existing constraints and
-- sequences, asserts each rule still bites, then rolls the data back.
-- nextval()/setval() are non-transactional, so rolling back would leave the
-- sequences advanced; instead every sequence in the schema is captured first and
-- restored with setval(last_value, is_called) afterwards (even if an assertion
-- fails midway, which is then re-raised).
begin;
set local search_path to ts_core_constraints_sequences, public, extensions;
do $$
declare
  saved jsonb := '{}';
  s record;
  r record;
  err text;
  n bigint;
  v bigint;
begin
  for s in select c.oid::regclass::text as rel from pg_class c
            where c.relkind = 'S' and c.relnamespace = 'ts_core_constraints_sequences'::regnamespace loop
    execute format('select last_value, is_called from %s', s.rel) into r;
    saved := saved || jsonb_build_object(s.rel, jsonb_build_array(r.last_value, r.is_called));
  end loop;

  begin
    -- sequences continue past the populated values (lower bound only; see verify)
    v := nextval('ticket_seq');
    assert v >= 1020 and (v - 1000) % 5 = 0, 'ticket_seq continues on its 5-step grid past 1015, got ' || v;
    insert into accounts (handle) values ('zed') returning id into v;
    assert v >= 6, 'accounts identity continues past 5, got ' || v;
    insert into orders (account_id, qty, unit_price) values (1, 4, 2.50) returning id into v;
    assert v >= 103, 'orders identity continues past 102, got ' || v;
    assert (select total from orders where id = v) = 10.00, 'stored generated total computed on insert';
    insert into notes (order_id, body) values (100, 'x') returning id into v;
    assert v >= 4, 'notes serial continues past 3, got ' || v;

    -- identity ALWAYS / generated stored reject explicit values
    begin
      insert into accounts (id, handle) values (999, 'forced');
      raise exception 'GENERATED ALWAYS identity accepted an explicit id';
    exception when generated_always then null; end;
    insert into accounts (id, handle) overriding system value values (999, 'forced');
    assert (select count(*) from accounts where id = 999) = 1, 'OVERRIDING SYSTEM VALUE inserts the id';
    begin
      insert into orders (account_id, qty, unit_price, total) values (1, 1, 1, 5);
      raise exception 'stored generated column accepted an explicit value';
    exception when generated_always then null; end;
    update orders set qty = 10 where id = 100;
    assert (select total from orders where id = 100) = 99.90, 'stored generated total recomputed on update';
    -- BY DEFAULT identity accepts an explicit id
    insert into orders (id, account_id, qty, unit_price) values (7777, 1, 1, 1);

    -- CHECK
    begin
      insert into accounts (handle, status) values ('bad', 'bogus');
      raise exception 'accounts check accepted status bogus';
    exception when check_violation then null; end;
    begin
      insert into orders (account_id, qty, unit_price) values (1, 0, 1);
      raise exception 'orders check accepted qty 0';
    exception when check_violation then null; end;

    -- NOT VALID check still guards new/changed rows, legacy row stays
    begin
      insert into notes (body) values ('way too long for this');
      raise exception 'NOT VALID check did not reject a new long row';
    exception when check_violation then null; end;
    begin
      update notes set order_id = null where id = 3;
      raise exception 'NOT VALID check did not reject an update of the legacy row';
    exception when check_violation then null; end;

    -- UNIQUE / partial unique
    begin
      insert into accounts (handle) values ('ALICE');
      raise exception 'live handle uniqueness (case-insensitive) not enforced';
    exception when unique_violation then null; end;
    begin
      insert into accounts (handle) values ('erin');
      raise exception 'live ''erin'' must collide with live ''Erin''';
    exception when unique_violation then null; end;
    insert into accounts (handle, status) values ('erin', 'closed');
    insert into accounts (handle, status) values ('ERIN', 'closed');   -- closed duplicates are fine
    begin
      insert into orders (account_id, qty, unit_price, ticket_no) values (1, 1, 1, 1000);
      raise exception 'ticket_no unique not enforced';
    exception when unique_violation then null; end;

    -- foreign keys
    begin
      insert into orders (account_id, qty, unit_price) values (4242, 1, 1);
      raise exception 'orders FK accepted a missing account';
    exception when foreign_key_violation then null; end;
    -- deferred FK: dangling reference is tolerated until checked
    insert into nodes values (10, 99);
    begin
      set constraints nodes_parent_fk immediate;
      raise exception 'deferred FK did not fire on SET CONSTRAINTS IMMEDIATE';
    exception when foreign_key_violation then null; end;
    set constraints nodes_parent_fk deferred;
    delete from nodes where id = 10;
    set constraints nodes_parent_fk immediate;
    set constraints nodes_parent_fk deferred;

    -- exclusion constraint
    begin
      insert into bookings values (10, 1, '[15,25)');
      raise exception 'exclusion constraint allowed an overlapping booking';
    exception when exclusion_violation then null; end;
    insert into bookings values (11, 2, '[20,30)');   -- other room / adjacent: fine
    insert into bookings values (12, 1, '[30,40)');

    -- ON DELETE CASCADE / SET NULL
    delete from accounts where id = 1;
    assert (select count(*) from orders where account_id = 1) = 0, 'cascade removed the account''s orders';
    assert (select count(*) from notes where id in (1, 2) and order_id is not null) = 0, 'SET NULL cleared notes.order_id';
    assert (select count(*) from notes) = 4, 'notes themselves survive SET NULL (3 + 1 inserted)';
  exception when assert_failure or others then   -- OTHERS does not catch assert_failure
    err := sqlerrm;
  end;

  -- restore every sequence to its captured position
  for s in select key as rel, value as v from jsonb_each(saved) loop
    perform setval(s.rel::regclass, (s.v ->> 0)::bigint, (s.v ->> 1)::boolean);
  end loop;
  if err is not null then raise exception 'touch failed: %', err; end if;
end $$;
rollback;
