# Customer Continuity Suite

Plain-SQL test cases to exercise Postgres and its extensions, both at a
point in time and across transitions (upgrades, replication, PITR, etc).
Every file connects as `postgres`, using only the access a customer has,
and assumes the standard Supabase configuration (roles, preloaded
libraries, and extensions).

## Quick start

```bash
# Point at a fresh database
export PGHOST=localhost PGUSER=postgres PGPASSWORD=... PGDATABASE=postgres PGSSLMODE=require

# Run everything
for phase in setup populate verify touch exercise teardown; do
  ./run.sh $phase || break
done

# Run a single phase for a single test case
./run.sh verify core_tables

# Check that cases obey the phase contract (specific cases, or all)
# Useful when adding new cases or for a quick full suite test
./conform.sh core_tables ext_citext
./conform.sh
```

## Test cases

The test structure is `cases/{case}/{phase}.sql`, where case is `core_<feature>`
for plain Postgres functionality and `ext_<extension>` for shipped extensions.

Test cases can define up to six "phases" to support testing upgrades, replication,
and more:

| Phase      | Purpose                                                                                                     | When it runs                                                                                    |
| ---------- | ----------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `setup`    | Create every object (extensions, schema, tables, indexes, functions). No rows                               | Before everything, on all nodes (including logical subscribers)                                 |
| `populate` | Create initial data (rows only)                                                                             | Before a transition (e.g. upgrade), on the writable source                                      |
| `verify`   | Read-only check that the data is intact and usable                                                          | After any `populate` or `touch`, especially after transitions, on every node, replicas included |
| `touch`    | Prove the objects `populate` created can still be written to (and restores objects for `verify`)            | After the transition, on writable nodes                                                         |
| `exercise` | Self-contained, point-in-time check. Can be run concurrently, covers pure functions, leaves nothing behind. | Any time, even multiple times concurrently, on writable nodes                                   |
| `teardown` | Remove everything the case created                                                                          | After everything. Cleanup. Safe to run twice.                                                   |

A case need not have all six (a case with nothing to set up may have only `exercise.sql`),
but separating phases in this way allows a driver to test interesting transitions:

| Transition                                  | Phase order                                                                                                                                                          |
| ------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Extension update, minor/major/image upgrade | `setup`, `populate` (old version) → change → `verify`, `touch`, `exercise`                                                                                           |
| Logical replication                         | `setup` on both sides, `populate` on the publisher → `verify` on the subscriber → cut over (drop the subscription) → `verify`, `touch`, `exercise` on the subscriber |
| Point-in-time recovery                      | `setup` → base backup → `populate` → note the time → `teardown` → recover to that time → `verify`                                                                    |

A phase file passes iff `psql -X -q -v ON_ERROR_STOP=1 -f <file>` exits 0.
Files use assertions, so drivers should connect directly and ensure
`plpgsql.check_asserts=on` in `PGOPTIONS`.

> Why `ASSERT` and not `pgTAP`: `verify` has to run on read-only nodes (hot standbys, read replicas),
> and `pgTAP` can't. Plain `ASSERT` also needs nothing installed beyond `psql`.

When adding new test cases, run `conform.sh [case ...]` to check that its phases
match the expectations here. `conform.sh` runs every phase at least twice in an
order that checks they pass and fail as expected. It also runs `exercise` in
parallel (see `CONFORM_CONCURRENCY`).

## Environment variables

Every variable the suite reads:

| Variable                                               | Meaning                                                                                                                                                                                                                                    |
| ------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `PG*`                                                  | Standard libpq connection settings (`PGHOST`, `PGPORT`, `PGUSER`, `PGDATABASE`, `PGSSLMODE`, ...)                                                                                                                                          |
| `PGPASSWORD`                                           | The password for `postgres`. `ext_dblink` and `ext_postgres_fdw` are n/a without it                                                                                                                                                        |
| `CONTINUITY_LOOPBACK_HOST`, `CONTINUITY_LOOPBACK_PORT` | Host and port `dblink` and `postgres_fdw` connect back to. Default: the server's own address and port as seen by the connection. Drivers should pass a stable host, because it is stored in server options and must survive the transition |
| `CONTINUITY_ECHO_URL`                                  | Optional base URL (no trailing slash) of an httpbin-style echo server that the database can reach, used by the `ext_pg_net` case. See "Optional echo server"                                                                               |
| `CONFORM_CONCURRENCY`                                  | Parallelism for `exercise`, only used by `conform.sh`.                                                                                                                                                                                     |

## Detailed Rules

Specific rules for the phase files:

- Connect as `postgres` only; no `supabase_admin`, catalog writes, server files.
- Only `psql` client features (`\if`, `\gset`, `\echo`). No pgTAP, no helper schema.
- `verify` checks only what `setup` and `populate` created. Platform state goes in `exercise`, asserted loosely.
- `setup` creates extensions (`create extension if not exists ... schema extensions`, in dependency order) so a
  driver can pre-install an older version first. `teardown` never drops them. `exercise` assumes `setup` ran and never
  creates extensions: copies of it run concurrently, and supautils re-runs an extension's after-create script even
  for `if not exists`, which races.
- Match SQLSTATE, not message text; messages differ between majors.
- Each case's lasting objects live in schema `ts_<case>`. Objects `exercise` creates for one run are named
  `tsx_<case>_<pid>`, so concurrent copies don't collide. If the state outlives the backend (for example
  `pg_stat_statements` entries survive a restart while pids repeat), use a random per-run token instead.

## Optional echo server

The `ext_pg_net` case can additionally exercise real 2xx behaviour through the pg_net worker.
Set `CONTINUITY_ECHO_URL` to the base URL of an HTTP echo server, with no trailing slash. The
URL must be reachable from the database server. When it is unset or empty, those checks are
skipped and the rest of the case runs as usual.

Echo contract (reference implementation is `nix/tests/http-mock-server.py`):

| Route                 | Response                                                                                                                                                                                                                             |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `GET /get`            | `{"args": {query params}, "headers": {request headers}, "url": "<request url>"}`                                                                                                                                                     |
| `GET /headers`        | `{"headers": {request headers}}`                                                                                                                                                                                                     |
| `GET /anything[/...]` | as `/get`, plus `"method"`, `"data"` and `"json"`                                                                                                                                                                                    |
| `POST /post`          | as `/get`, plus `"data"` (raw body as a string) and `"json"` (the body parsed, when the request is `application/json`)                                                                                                               |
| `GET /delay/<n>`      | waits `n` seconds, then answers `200` with a JSON object (the body is not checked). The case uses `/delay/1` and `/delay/2`, so supporting delays up to 5 s is enough; the reference mock caps `n` at 5 s and answers `{"delay": n}` |

Every route answers `200` with `Content-Type: application/json` and a JSON object.
Header-name casing is not guaranteed (the case compares names case-insensitively), and a query or header
value may be a string or a one-element array. The case sends a per-backend `tsx_pid` query argument so
concurrent copies stay apart. The server must handle concurrent requests (`conform.sh` runs copies of the case
at once, and `/delay/<n>` must not block other requests).
