-- ext_moddatetime setup: moddatetime in `extensions`; a table whose
-- updated_at column is maintained by a BEFORE UPDATE trigger. No rows.
create schema if not exists extensions;
create extension if not exists moddatetime with schema extensions;

create schema ts_ext_moddatetime;
set search_path = ts_ext_moddatetime, extensions, public;

create table ts_ext_moddatetime.notes (
  id         int primary key,
  body       text not null,
  updated_at timestamptz not null default '2000-01-01 00:00:00+00'
);
create trigger notes_moddatetime
  before update on ts_ext_moddatetime.notes
  for each row execute function moddatetime('updated_at');
