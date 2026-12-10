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

Test cases can define up to six "phases", plus one `before-major-N` per major upgrade that
needs customer action, to support testing upgrades, replication, and more:

| Phase            | Purpose                                                                                                     | When it runs                                                                                    |
| ---------------- | ----------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `setup`          | Create every object (extensions, schema, tables, indexes, functions). No rows                               | Before everything, on all nodes (including logical subscribers)                                 |
| `populate`       | Create initial data (rows only)                                                                             | Before a transition (e.g. upgrade), on the writable source                                      |
| `verify`         | Read-only check that the data is intact and usable                                                          | After any `populate` or `touch`, especially after transitions, on every node, replicas included |
| `touch`          | Prove the objects `populate` created can still be written to (and restores objects for `verify`)            | After the transition, on writable nodes                                                         |
| `exercise`       | Self-contained, point-in-time check. Can be run concurrently, covers pure functions, leaves nothing behind. | Any time, even multiple times concurrently, on writable nodes                                   |
| `teardown`       | Remove everything the case created                                                                          | After everything. Cleanup. Safe to run twice.                                                   |
| `before-major-N` | Do any required work before upgrading to major N (drop deprecated extension, etc). Safe to run twice        | Before a major upgrade to N, after `populate`, on the writable source                           |

A case need not have all of them (a case with nothing to set up may have only `exercise.sql`),
but separating phases in this way allows a driver to test interesting transitions:

| Transition                            | Phase order                                                                                                                                                          |
| ------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Extension update, minor/image upgrade | `setup`, `populate` (old version) → change → `verify`, `touch`, `exercise`                                                                                           |
| Major upgrade (e.g. 15 to 17)         | `setup`, `populate` (old major) → `before-major-N` (for every N in between) → upgrade → `verify`, `touch`, `exercise`                                                |
| Logical replication                   | `setup` on both sides, `populate` on the publisher → `verify` on the subscriber → cut over (drop the subscription) → `verify`, `touch`, `exercise` on the subscriber |
| Point-in-time recovery                | `setup` → base backup → `populate` → note the time → `teardown` → recover to that time → `verify`                                                                    |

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
  driver can pre-install an older version first.
- `exercise` assumes `setup` ran and never creates extensions itself.
- `teardown` never drops extensions. If necessary, do so in `before-major-N`.
- Match SQLSTATE, not message text; messages differ between majors.
- Each case's lasting objects live in schema `ts_<case>`. Objects `exercise` creates for one run are named
  `tsx_<case>_<pid>`, so concurrent copies don't collide. If the state outlives the backend (for example
  `pg_stat_statements` entries survive a restart while pids repeat), use a random per-run token instead.

## Handling target, environment, and version differences

To detect real regressions, the suite needs to pass cleanly across versions and platforms, with
and without some environmental dependencies (e.g. the echo server). This means skipping some
assertions, sometimes, and we should do so as locally and narrowly as appropriate.

Here are some guidelines with examples in the suite:

- **Something required is missing** (extension not shipped on this major, `PGPASSWORD`, the echo server): skip
  gracefully. Make the whole case n/a if nothing can run (`ext_timescaledb`), otherwise skip only the dependent
  checks (`ext_pg_net` without `CONTINUITY_ECHO_URL`).
- **A known failure on one target** (point release regression, Darwin-only difference): skip as locally as
  possible, keyed on what is broken (extension version, platform, or a behavioural probe such as
  `lower('É') = 'é'`), so it is re-evaluated on the next release. Don't make a skip wider or longer-lived than
  necessary (`ext_pg_net` on macOS with pg_net < 0.20.5, `core_database_defaults` on Darwin, `ext_citext` on a
  `C` ctype database).
- **Genuine differences between majors:** make the assertion portable first (SQLSTATE not message text, values not
  text, lower bounds not exact counts), and branch only where the feature really differs (`ext_pg_walinspect`,
  `core_queries`).
- **Known bad inputs** that crash or wedge something: leave them out, with a short comment in `setup.sql` or
  `exercise.sql` saying what and why (`ext_pg_net`, `core_json`).

Suggested notice wording: `continuity: <case> not applicable: <reason>` for a whole case, and
`continuity: <case> skipped: <what> (<reason>)` for part of one. `conform.sh` reads the first form
from `setup.sql` and reports `<case>: n/a`. A whole-case guard starts every phase file. In `setup`, `populate`,
`teardown` and `before-major-N` it exits successfully with the n/a notice. In `verify`, `touch` and `exercise`
it fails instead if the case's schema already exists (objects were created but the extension or credential is
gone), so a transition that loses an extension is a failure, not an `ok`. When an extension still ships on the new
major but the platform requires removing it before upgrading (`ext_pgjwt`), `before-major-N` drops it
and the guard in `verify`, `touch` and `exercise` checks that it is installed instead of available.
The usual guard:

```sql
select exists (select 1 from pg_available_extensions where name = 'timescaledb') as avail,
       to_regnamespace('ts_ext_timescaledb') is not null as present \gset
\if :avail
\else
  \if :present  -- verify, touch, exercise only
    do $$ begin raise exception 'continuity: ext_timescaledb: case objects exist but timescaledb is not available on this server'; end $$;
  \endif
  \echo continuity: ext_timescaledb not applicable: timescaledb is not available on this server
  \quit
\endif
```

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
