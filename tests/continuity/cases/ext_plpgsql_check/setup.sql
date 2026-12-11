-- ext_plpgsql_check setup: plpgsql_check (also in shared_preload_libraries on
-- the standard image) and a small table with plpgsql functions: one clean and
-- several with a deterministic static-analysis finding. plpgsql binds late,
-- so the broken ones are created without error; plpgsql_check finds them.
create schema if not exists extensions;
create extension if not exists plpgsql_check with schema extensions;

create schema ts_ext_plpgsql_check;

create table ts_ext_plpgsql_check.items (id int primary key, qty int not null);

create function ts_ext_plpgsql_check.good(p_id int) returns int language plpgsql as $$
declare
  v int;
begin
  select qty into v from ts_ext_plpgsql_check.items where id = p_id;
  return coalesce(v, 0);
end $$;

create function ts_ext_plpgsql_check.bad_column(p_id int) returns int language plpgsql as $$
declare
  v int;
begin
  select nosuchcol into v from ts_ext_plpgsql_check.items where id = p_id;
  return v;
end $$;

create function ts_ext_plpgsql_check.bad_table() returns void language plpgsql as $$
begin
  insert into ts_ext_plpgsql_check.no_such_table values (1);
end $$;

create function ts_ext_plpgsql_check.unused_variable(p_id int) returns int language plpgsql as $$
declare
  v int;
  never_read int := 3;
begin
  v := p_id;
  return v;
end $$;

create function ts_ext_plpgsql_check.missing_return(p_id int) returns int language plpgsql as $$
begin
  if p_id > 0 then
    return 1;
  end if;
end $$;
