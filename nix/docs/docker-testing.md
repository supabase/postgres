# Docker Image Testing

This document describes how to test PostgreSQL Docker images against the pg_regress test suite.

## Overview

The `docker-image-test` app builds one of the Nix-built Docker images (`nix/packages/docker-image-nix*.nix`) and runs the existing `nix/tests/` test suite against it. This validates that Docker images work correctly before deployment.

## Quick Start

```bash
# Test PostgreSQL 17 image
nix run .#docker-image-test -- 17

# Test PostgreSQL 15 image
nix run .#docker-image-test -- 15

# Test OrioleDB 17 image
nix run .#docker-image-test -- orioledb-17

# Test the multigres images
nix run .#docker-image-test -- multigres-17
nix run .#docker-image-test -- multigres-orioledb-17
```

## Requirements

- Docker
- Nix (provides psql and pg_regress from the flake)

## Usage

```
Usage: nix run .#docker-image-test -- [OPTIONS] IMAGE

Test a Nix-built PostgreSQL Docker image against the pg_regress test suite.

Arguments:
  IMAGE         15, 17, orioledb-17, multigres-17 or multigres-orioledb-17

Options:
  -h, --help    Show this help message
  --no-build    Skip building the image (use existing pg-docker-test:<IMAGE>)
  --keep        Keep the container running after tests (for debugging)
  --image REF   Test an already loaded image; implies --no-build
```

### Examples

```bash
# Build and test
nix run .#docker-image-test -- 17

# Test without rebuilding (faster iteration)
nix run .#docker-image-test -- --no-build 17

# Keep container running for debugging
nix run .#docker-image-test -- --keep 17
# Then connect with:
# psql -h localhost -p 5435 -U supabase_admin postgres
```

## How It Works

1. **Build** - Builds the image with `nix build .#docker-image-nix-<IMAGE>` and loads it into Docker
2. **Start** - Runs container with PostgreSQL exposed on a test port
3. **Wait** - Waits for PostgreSQL to be ready (pg_isready)
4. **HTTP Mock** - Starts the HTTP mock server inside the container for `http` extension tests
5. **Setup** - Runs `prime.sql` to enable all extensions, creates `test_config` table
6. **Patch** - Copies test files to temp dir, patches expected outputs for Docker-specific differences
7. **Test** - Runs pg_regress with version-filtered test files
8. **Compare** - Checks output against patched expected files
9. **Report** - Shows pass/fail, prints diffs on failure
10. **Cleanup** - Removes container (unless `--keep`)

## Version Mapping

| Image                 | Test Port | Test Filter                              |
| --------------------- | --------- | ---------------------------------------- |
| 15                    | 5436      | `z_15_*.sql` + common                    |
| 17                    | 5435      | `z_17_*.sql` + common                    |
| orioledb-17           | 5437      | `z_orioledb-17_*.sql` + common           |
| multigres-17          | 5438      | `z_multigres-17_*.sql` + common          |
| multigres-orioledb-17 | 5439      | `z_multigres-orioledb-17_*.sql` + common |

## Test Filtering

Tests in `nix/tests/sql/` are filtered by PostgreSQL version:

- Files without `z_` prefix run for **all versions**
- Files starting with `z_15_` run only for PostgreSQL 15
- Files starting with `z_17_` run only for PostgreSQL 17
- Files starting with `z_orioledb-17_` run only for OrioleDB 17

## CI Integration

The tests run in `.github/workflows/docker-image-test.yml` for every image on arm64 and x86_64.

## Debug Image Variants

Every image also has a `-debug` variant: the same image plus an extra layer of
debugging tools (`strace`, `gdb`, `perf`, `ps`/`top` from procps, `less`, `lsof`
and `ip`). `psql` and the other Postgres client tools are already in the base
image. The base images do not ship these tools, so use the debug variant only
when you need them.

```bash
nix build .#docker-image-nix-17-debug --no-link --print-out-paths   # also: -15-, -orioledb-17-, -multigres-17-, -multigres-orioledb-17-
"$(nix build .#docker-image-nix-17-debug --no-link --print-out-paths)" | docker load
# tags: supabase-postgres-nix:17-debug, supabase-postgres-nix:multigres-17-debug, ...
```

Attach it to a running container by sharing its PID and network namespaces. The
target's filesystem is visible under `/proc/<pid>/root`. `ptrace` needs
`SYS_PTRACE`:

```bash
docker run --rm -it --entrypoint bash \
  --pid=container:<target> --network=container:<target> --cap-add=SYS_PTRACE \
  supabase-postgres-nix:17-debug
# inside: ps aux; strace -f -p <postgres pid>; gdb -p <pid>; psql -h localhost -U supabase_admin postgres

# Kubernetes: ephemeral debug container next to the target
kubectl debug -it <pod> --target=<container> --image=<registry>/supabase-postgres-nix:17-debug \
  --profile=sysadmin -- bash
```

Notes:

- The image is not published yet; load it from a local build or from CI.
- `perf` needs `--privileged` (or `CAP_PERFMON`) and kernel support; the Postgres
  binaries have no debug symbols, so `gdb` backtraces show function names only.
- `nix` itself is not included: the image has no Nix daemon, so it would only add
  size. Use `nix shell nixpkgs#<tool>` on a host, or add the package to
  `debugContents` in `nix/packages/docker-image-common.nix`.
- CI builds each `-debug` variant on arm64 and x86_64 and runs a smoke test
  (`docker-image-test.yml`): tools run, `ps` sees the target, `strace` attaches to PID 1 and,
  for the standard images, `psql` connects through the shared network namespace.

## Debugging Failed Tests

When tests fail, the script outputs `regression.diffs` showing the differences between expected and actual output.

To investigate further:

```bash
# Run with --keep to preserve container
nix run .#docker-image-test -- --keep 17

# Connect to the running database
psql -h localhost -p 5435 -U supabase_admin postgres

# Run individual test manually
psql -h localhost -p 5435 -U supabase_admin postgres -f nix/tests/sql/pgroonga.sql
```

## Relationship to Nix Checks

This script complements `nix flake check` which tests the Nix-built PostgreSQL packages directly. The Docker tests validate that:

1. Docker image builds correctly
2. Extensions are properly installed in the container
3. Configuration files are correctly applied
4. The containerized PostgreSQL behaves the same as the Nix-built version

## Known Differences (Auto-Patched)

The `http` test is patched to use `http_mock_host` instead of `localhost`, because the container cannot reach the host's mock server.

These patches are applied to a temporary copy of the test files - the original files are never modified.

### OrioleDB-Specific Test Files

For tests that produce different output under OrioleDB (due to the orioledb extension being loaded or different storage behavior), create OrioleDB-specific versions:

- `nix/tests/sql/z_orioledb-17_<testname>.sql` - OrioleDB version of the test
- `nix/tests/expected/z_orioledb-17_<testname>.out` - Expected output for OrioleDB

When an OrioleDB variant exists, the common test is automatically skipped for OrioleDB runs. This approach is used by both the Docker test script and Nix flake checks.

## Adding New Tests

1. Add SQL file to `nix/tests/sql/`
2. Add expected output to `nix/tests/expected/`
3. For version-specific tests, prefix with `z_15_`, `z_17_`, or `z_orioledb-17_`

See existing tests for examples.
