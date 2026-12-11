-- ext_insert_username exercise: insert_username stamps the current user into a column on insert and update.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
begin;
select 'tsx_ext_insert_username_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create table t (id int, who text);
create trigger t_who before insert or update on t
  for each row execute function insert_username('who');
do $$
begin
  insert into t values (1, 'someone else'), (2, null);
  assert (select count(*) from t where who = current_user) = 2, 'insert stamps current_user over whatever was supplied';
  update t set who = 'forged' where id = 1;
  assert (select who from t where id = 1) = current_user, 'update re-stamps current_user';
  assert (select who from t where id = 1) = 'postgres', 'connected as postgres';
end $$;
rollback;
