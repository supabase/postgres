-- ext_moddatetime touch: an UPDATE through the existing trigger stamps
-- updated_at with the transaction time; rolled back so verify still passes.
begin;
set local search_path = ts_ext_moddatetime, extensions, public;
do $$
declare
  t0 timestamptz := clock_timestamp();
begin
  update ts_ext_moddatetime.notes set body = 'changed' where id = 1;
  assert (select updated_at from ts_ext_moddatetime.notes where id = 1) >= t0 - interval '1 minute'
     and (select updated_at from ts_ext_moddatetime.notes where id = 1) <= clock_timestamp() + interval '1 minute',
    'updated_at set to about now by the trigger, got ' || (select updated_at from ts_ext_moddatetime.notes where id = 1);
  assert (select updated_at from ts_ext_moddatetime.notes where id = 2) = '2000-01-01 00:00:00+00', 'other row untouched';
  update ts_ext_moddatetime.notes set updated_at = '1999-01-01 00:00:00+00' where id = 2;
  assert (select updated_at from ts_ext_moddatetime.notes where id = 2) > '2020-01-01', 'trigger overrides an explicit updated_at';
  insert into ts_ext_moddatetime.notes (id, body) values (3, 'third');
  assert (select updated_at from ts_ext_moddatetime.notes where id = 3) = '2000-01-01 00:00:00+00', 'insert does not fire the update trigger';
end $$;
rollback;
