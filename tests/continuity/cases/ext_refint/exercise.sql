-- ext_refint exercise: legacy referential-integrity triggers check_primary_key / check_foreign_key.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'refint') as need \gset
\if :need
do $$
begin
  create extension if not exists refint schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_refint_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create table pkt (id int primary key);
create table fkt (id int, ref int);
create trigger t_check before insert or update on fkt
  for each row execute function check_primary_key('ref', 'pkt', 'id');
create trigger t_cascade after delete or update on pkt
  for each row execute function check_foreign_key(1, 'cascade', 'id', 'fkt', 'ref');
insert into pkt values (1), (2);
do $$
begin
  begin
    insert into fkt values (1, 99);
    assert false, 'check_primary_key must reject a dangling reference';
  exception when others then
    assert sqlerrm = 'tuple references non-existent key', 'unexpected error: ' || sqlerrm;
  end;
  insert into fkt values (1, 1), (2, 2);
  assert (select count(*) from fkt) = 2, 'valid references accepted';
  update pkt set id = 10 where id = 2;
  assert (select ref from fkt where id = 2) = 10, 'cascade update moved the referencing row';
  delete from pkt where id = 1;
  assert (select array_agg(id) from fkt) = '{2}', 'cascade delete removed the referencing row';
end $$;
rollback;
