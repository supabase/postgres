-- ext_moddatetime verify: read-only; rows untouched since populate, and the
-- trigger is still attached to the BEFORE UPDATE event and the function.
begin transaction read only;
set local search_path = ts_ext_moddatetime, extensions, public;

do $$
begin
  assert (select count(*) from ts_ext_moddatetime.notes) = 2, 'notes has 2 rows';
  assert (select updated_at from ts_ext_moddatetime.notes where id = 1) = '2000-01-01 00:00:00+00', 'updated_at unchanged by insert, id 1';
  assert (select body from ts_ext_moddatetime.notes where id = 2) = 'second', 'body of id 2';
  assert (select count(*) from pg_trigger t join pg_proc p on p.oid = t.tgfoid
           where t.tgrelid = 'ts_ext_moddatetime.notes'::regclass and t.tgname = 'notes_moddatetime'
             and p.proname = 'moddatetime' and not t.tgisinternal and t.tgenabled = 'O'
             and (t.tgtype & 2) = 2 and (t.tgtype & 16) = 16 and (t.tgtype & 1) = 1) = 1,
    'row-level BEFORE UPDATE trigger moddatetime is present and enabled';
end $$;

commit;
