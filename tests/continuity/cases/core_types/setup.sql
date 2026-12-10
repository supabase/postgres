-- core_types setup: user-defined types a dump/restore or pg_upgrade must carry
-- over: an enum that grew AFTER creation (labels inserted before/after existing
-- ones, so its sort order is not the creation order), domains with constraints,
-- a composite type used as a column, a custom range type (with its implicit
-- multirange), built-in range/multirange columns, arrays of enum/composite/domain
-- and jsonb. No rows (populate.sql adds them).
create schema ts_core_types;
set search_path to ts_core_types, public, extensions;

create type mood as enum ('sad', 'ok');
alter type mood add value 'happy';              -- after ok
alter type mood add value 'meh' before 'ok';    -- between sad and ok
alter type mood add value 'ecstatic' after 'happy';

create domain posint as int not null default 1 check (value > 0);
create domain zip as text constraint zip_format check (value ~ '^[0-9]{5}$');

create type address as (line1 text, city text, zip zip);

create type score_range as range (subtype = numeric);

create table items (
  id     int primary key,
  mood   mood not null,
  qty    posint,
  addr   address,
  addrs  address[] not null default '{}',
  moods  mood[] not null default '{}',
  valid  daterange,
  slots  int4multirange not null default '{}',
  score  score_range,
  scores score_multirange,
  doc    jsonb not null default '{}'
);
create index items_mood_idx on items (mood, id);
create index items_valid_idx on items using gist (valid);
create index items_doc_idx on items using gin (doc);
