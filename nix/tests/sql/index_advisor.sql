set role postgres;
create extension hypopg with schema extensions;
create extension index_advisor with schema extensions;
reset role;

create schema v;

create table v.book(
  id int primary key,
  title text not null
);

select
  index_statements, errors
from
  index_advisor('select id from v.book where title = $1');

drop schema v cascade;
drop extension index_advisor;
drop extension hypopg;
