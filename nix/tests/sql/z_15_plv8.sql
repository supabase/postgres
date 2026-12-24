/*
This test is excluded from the Postgres 17 suite because it does not ship
with the Supabase PG17 image
*/

-- Let JavaScript call V8 intrinsics like %GetOptimizationStatus, so we can check that the JIT runs.
-- Compile on the main thread so the optimization status is ready when we read it.
-- V8 reads these flags once, when it starts in this session, so set them before any JavaScript runs.
set plv8.v8_flags = '--allow-natives-syntax --no-concurrent-recompilation';

create extension if not exists plv8;

create schema v;

-- create a function to perform some JavaScript operations
create function v.multiply_numbers(a integer, b integer)
  returns integer
  language plv8
as $$
  return a * b;
$$;

select
  v.multiply_numbers(3, 4);

-- JSON round trip, regular expressions, dates, typed arrays and big numbers
create function v.js_misc()
  returns jsonb
  language plv8
as $$
  var rows = [];
  for (var i = 0; i < 100000; i++) rows.push({id: i, tags: ['x', 'y']});
  var m = 'user-42@example.com'.match(/^([a-z]+)-(\d+)@(.+)$/);
  var ta = new Float64Array(1000);
  for (var i = 0; i < ta.length; i++) ta[i] = Math.sqrt(i);
  return {
    json_sum: JSON.parse(JSON.stringify(rows)).reduce(function (s, o) { return s + o.id; }, 0),
    re: [m[1], m[2], m[3]],
    replaced: 'a.b.c'.replace(/\./g, '/'),
    date: new Date(Date.UTC(2020, 1, 29)).toISOString(),
    sqrt_sum: Math.round(ta.reduce(function (s, x) { return s + x; }, 0)),
    big: (2 ** 53).toString()
  };
$$;

select v.js_misc();

-- Call f often enough that V8 optimizes it with TurboFan, and make garbage for the GC on the way.
-- Bits 16 (optimized) and 32 (TurboFan) of %GetOptimizationStatus are from V8 9.7.
-- The short run is the control: f stays in the interpreter.
create function v.js_hot(n integer)
  returns jsonb
  language plv8
as $$
  function f(x) { return (x * 31 + 7) % 1000003; }
  var acc = 0, junk;
  for (var i = 0; i < n; i++) {
    acc = (acc + f(i)) % 1000000007;
    if (i % 1000 === 0) junk = new Array(100).fill(i).map(String);
  }
  var status = %GetOptimizationStatus(f);
  return {acc: acc, optimized: (status & 16) !== 0, turbofan: (status & 32) !== 0};
$$;

select v.js_hot(2000000);

select v.js_hot(10);

-- SPI: execute, prepare, and a subtransaction that rolls back
create table v.t (id integer primary key, val text);

create function v.js_spi()
  returns jsonb
  language plv8
as $$
  plv8.execute('insert into v.t select g, $1 || g from generate_series(1, 1000) g', ['v']);
  var plan = plv8.prepare('select count(*)::integer as c from v.t where id <= $1', ['integer']);
  var c = plan.execute([500])[0].c;
  plan.free();
  var caught = null;
  try {
    plv8.subtransaction(function () {
      plv8.execute("insert into v.t values (2000, 'rolled back')");
      plv8.execute("insert into v.t values (1, 'duplicate')");
    });
  } catch (e) {
    caught = e.message;
  }
  var total = plv8.execute('select count(*)::integer as c from v.t')[0].c;
  return {c: c, caught: caught, total: total};
$$;

select v.js_spi();

-- a JavaScript exception becomes a Postgres error
create function v.js_throw()
  returns integer
  language plv8
as $$
  throw new Error('boom');
$$;

select v.js_throw();

-- trigger
create table v.trig (id integer, val text);

create function v.js_upper()
  returns trigger
  language plv8
as $$
  NEW.val = NEW.val.toUpperCase();
  return NEW;
$$;

create trigger js_upper before insert on v.trig for each row execute function v.js_upper();

insert into v.trig values (1, 'shout');

select * from v.trig;

-- set returning function
create function v.js_squares(n integer)
  returns setof integer
  language plv8
as $$
  for (var i = 0; i < n; i++) plv8.return_next(i * i);
$$;

select sum(x) from v.js_squares(1000) x;

drop schema v cascade;
