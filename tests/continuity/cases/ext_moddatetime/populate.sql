-- ext_moddatetime populate: two notes with a fixed old updated_at. Inserts do
-- not fire the BEFORE UPDATE trigger, so the stamp stays at 2000-01-01.
set search_path = ts_ext_moddatetime, extensions, public;

insert into ts_ext_moddatetime.notes (id, body) values (1, 'first'), (2, 'second');
