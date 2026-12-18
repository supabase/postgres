-- ext_citext touch: writes through the existing table and indexes, then rolls back.
begin;
set local search_path = ts_ext_citext, extensions, public;
do $$
begin
  begin
    insert into ts_ext_citext.users (id, email, name) values (100, 'ALICE@example.COM', 'x');
    assert false, 'unique index must reject an email differing only in case';
  exception when unique_violation then null;
  end;

  insert into ts_ext_citext.users (id, email, name) values (101, 'Zed@Example.com', 'zed');
  assert (select id from ts_ext_citext.users where email = 'zed@example.com') = 101, 'inserted row found case-insensitively';
  update ts_ext_citext.users set email = 'BOB@EXAMPLE.ORG' where id = 2;
  assert (select email::text from ts_ext_citext.users where id = 2) = 'BOB@EXAMPLE.ORG', 'updated email keeps its case';
  assert (select id from ts_ext_citext.users where email = 'bob@example.org') = 2, 'updated email found case-insensitively';
  assert (select count(*) from ts_ext_citext.users where email = 'bob@example.com') = 0, 'old email gone';
  delete from ts_ext_citext.users where email = 'ZED@example.com';
  assert (select count(*) from ts_ext_citext.users) = 6, 'delete by case-insensitive match';
end $$;
rollback;
