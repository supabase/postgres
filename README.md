# Getting Started with Supabase Postgres

This guide covers getting up and running with Supabase Postgres. After reading this guide, you will understand:

- What Supabase Postgres provides and why you might want to use it
- How the project is organized and what each directory contains
- How to build and run Postgres with extensions locally
- The basics of working with the extension ecosystem

---

## What is Supabase Postgres?

Supabase Postgres is a batteries-included PostgreSQL distribution that provides unmodified PostgreSQL with a curated set of the most useful extensions pre-installed. Think of it as PostgreSQL with superpowers - you get the reliability and power of standard PostgreSQL, plus immediate access to extensions for tasks like:

- Full-text search and indexing
- Geospatial data processing
- Time-series data management
- JSON validation and GraphQL support
- Cryptography and security
- Message queuing
- And much more

The goal is simple: make it fast and easy to get started with a production-ready PostgreSQL setup without having to hunt down, compile, and configure dozens of extensions yourself.

## Philosophy

Supabase Postgres follows these core principles:

1. **Unmodified PostgreSQL** - We don't fork or modify PostgreSQL itself. You get standard PostgreSQL with extensions.
2. **Curated Extensions** - We include well-maintained, production-tested extensions that solve real problems.
3. **Multi-version Support** - Currently supporting PostgreSQL 15, 17, and OrioleDB-17.
4. **Ready for Production** - Configured with sensible defaults for replication, security, and performance.
5. **Open Source** - Everything is open source and can be self-hosted.

## Directory Structure

Here's a comprehensive overview of the project's directory structure:

| File/Directory                    | Purpose                                                                                           |
| --------------------------------- | ------------------------------------------------------------------------------------------------- |
| **nix/**                          | Core build system directory containing all Nix expressions for building PostgreSQL and extensions |
| nix/postgresql/                   | PostgreSQL version configurations, patches, and base package definitions                          |
| nix/ext/                          | Individual extension package definitions and build configurations                                 |
| nix/ext/wrappers/                 | Wrapper scripts and utilities for extensions                                                      |
| nix/ext/tests/                    | Extension-specific integration test suites implemented using nixos-test                           |
| nix/overlays/                     | Nix overlays for customizing and overriding package definitions                                   |
| nix/tools/                        | Build tools, utilities, and helper scripts                                                        |
| nix/docker/                       | Docker image build definitions using Nix                                                          |
| nix/tests/                        | postgres specific test suites for validating builds, including pg_regress tests                   |
| nix/tests/smoke/                  | Quick smoke tests for basic functionality                                                         |
| nix/tests/migrations/             | Migration and upgrade test scenarios                                                              |
| nix/tests/expected/               | Expected `pg_regress` test outputs for validation                                                 |
| nix/tests/sql/                    | SQL test scripts that are run in `pg_regress` tests                                               |
| nix/docs/                         | Build system documentation                                                                        |
| **ansible/**                      | Infrastructure as Code for server configuration and deployment of production hosted AWS AMI image |
| ansible/playbook.yml              | Main Ansible playbook for PostgreSQL/PostgREST/pgbouncer/Auth server setup                        |
| ansible/tasks/                    | Modular Ansible tasks for specific configuration steps                                            |
| ansible/files/                    | Static files, scripts, and templates used by Ansible                                              |
| ansible/postgres_release.yml      | Packaged Postgres release version per major (Docker/AMI tags)                                     |
| ansible/vars.yml                  | AMI version tracking, legacy package version tracking                                             |
| **migrations/**                   | Database migration management and upgrade tools                                                   |
| migrations/db/                    | Database schema migrations                                                                        |
| migrations/db/migrations/         | Individual migration files                                                                        |
| migrations/db/init-scripts/       | Database initialization scripts                                                                   |
| migrations/tests/                 | Migration testing infrastructure                                                                  |
| migrations/tests/database/        | Database-specific migration tests                                                                 |
| migrations/tests/storage/         | Storage-related migration tests                                                                   |
| migrations/tests/extensions/      | Extension migration tests                                                                         |
| Dockerfile-15                     | Docker image definition for PostgreSQL 15                                                         |
| Dockerfile-17                     | Docker image definition for PostgreSQL 17                                                         |
| **tests/**                        | Integration and system tests                                                                      |
| testinfra/                        | Infrastructure tests using pytest framework                                                       |
| tests/                            | General integration test suites                                                                   |
| **docs/**                         | Additional documentation, images, and resources                                                   |
| **packer/**                       | Packer templates and AWS EBS surrogate scripts for AMI creation                                   |
| packer/{amd64,arm64}.vars.pkr.hcl | Architecture-specific Packer variables (e.g. instance type)                                       |
| **http/**                         | HTTP-related configurations and files                                                             |
| **rfcs/**                         | Request for Comments - design documents and proposals                                             |
| **db/**                           | Database-related utilities and configurations                                                     |
| **.github/**                      | GitHub-specific configurations (Actions, templates, etc.)                                         |
| **Root Config Files**             |                                                                                                   |
| .gitignore                        | Git ignore patterns                                                                               |
| .envrc.recommended                | Recommended environment variables for development                                                 |
| CONTRIBUTING.md                   | Contribution guidelines                                                                           |
| README.md                         | Main project documentation                                                                        |

## Key Concepts

### Extensions

Extensions are the superpower of PostgreSQL. They add functionality without modifying the core database. Supabase Postgres includes dozens of pre-built extensions covering:

- **Data Types & Validation** - pg_jsonschema, pg_hashids
- **Search & Indexing** - pgroonga, rum, hypopg
- **Geospatial** - PostGIS, pgrouting
- **Time-series** - TimescaleDB
- **Security** - pgsodium, vault, pgaudit
- **Development** - pgtap, plpgsql_check
- **And many more...**

### Multi-version Support

The project supports multiple PostgreSQL versions simultaneously:

- **PostgreSQL 15** - Stable, battle-tested version
- **PostgreSQL 17** - Latest features and improvements
- **OrioleDB-17** - Experimental storage engine for PostgreSQL 17

Each version has its own set of compatible extensions defined in the Nix build system.

### Build System (Nix)

The project uses Nix as its build system, which provides:

- **Reproducible Builds** - Same input always produces the same output
- **Declarative Configuration** - Define what you want, not how to build it
- **Dependency Management** - Automatic handling of complex dependency trees
- **Cross-platform Support** - Build for Linux, macOS, and more

## Common Tasks

To skip hours of building and download packages instead, start using the Supabase Postgres Nix binary cache: [nix/docs/binary-cache.md](nix/docs/binary-cache.md).

### Building Locally

To build PostgreSQL with extensions locally:

```bash
# Build PostgreSQL 15 with extensions
nix build .#psql_15/bin

# Build PostgreSQL 17
nix build .#psql_17/bin

# Build a specific extension
nix build .#psql_17.exts.pg_graphql
```

### Running Tests

```bash
# Run all tests
nix flake check -L

# Run one test suite for one version (for macos apple silicon for example)
# Suites: regress, isolation, migrations, smoke, prime
nix build .#checks.aarch64-darwin.psql_17-regress -L
```

### Creating Docker Images

```bash
# Build Docker image for PostgreSQL 15
docker build -f Dockerfile-15 -t supabase-postgres:15 .

# Build Docker image for PostgreSQL 17
docker build -f Dockerfile-17 -t supabase-postgres:17 .
```

## Next Steps

Now that you understand the basics of Supabase Postgres:

- Check the [build guide](nix/docs/build-postgres.md) and [Docker docs](nix/docs/docker.md) for deployment options
- Explore the [Extension Documentation](#) to learn about available extensions
- Review [Contributing Guidelines](CONTRIBUTING.md) if you want to contribute
- Join the [Supabase Community](https://github.com/supabase/postgres/discussions) for questions and discussions

## Getting Help

- **GitHub Issues** - For bugs and feature requests
- **Discussions** - For questions and general discussion
- **[nix/docs](nix/docs/README.md)** - For detailed documentation
- **Discord** - For real-time chat with the community

---

This is the same PostgreSQL build that powers [Supabase](https://supabase.io), battle-tested in production by over one million projects.

## Primary Features

- ✅ Postgres [15](https://www.postgresql.org/docs/15/index.html), [17](https://www.postgresql.org/docs/17/index.html), and [orioledb-17](https://github.com/orioledb/orioledb).
- ✅ Ubuntu 24.04 (Noble Numbat).
- ✅ [wal_level](https://www.postgresql.org/docs/current/runtime-config-wal.html) = logical and [max_replication_slots](https://www.postgresql.org/docs/current/runtime-config-replication.html) = 5. Ready for replication.
- ✅ [Large Systems Extensions](https://github.com/aws/aws-graviton-getting-started#building-for-graviton-and-graviton2). Enabled for ARM images.

## Extensions

Extension versions are pinned per PostgreSQL major version in
[`nix/ext/versions.json`](nix/ext/versions.json).

To list the current Postgres and extension versions:

```bash
cat "$(nix build .#versions --no-link --print-out-paths)"
```

## Additional Goodies

_This is only available for our AWS EC2_

| Goodie                                        |                                                          Version                                                           | Description                                            |
| --------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------: | ------------------------------------------------------ | --- |
| [PgBouncer](https://www.pgbouncer.org/)       |                              [1.25.1](http://www.pgbouncer.org/changelog.html#pgbouncer-125x)                              | Set up Connection Pooling.                             |
| [PostgREST](https://postgrest.org/en/latest/) |                             [v17.1](https://github.com/supabase/postgrest/releases/tag/v17.1)                              | Instantly transform your database into an RESTful API. |
| [WAL-G](https://github.com/wal-g/wal-g#wal-g) | [v2.0.1](https://github.com/wal-g/wal-g/releases/tag/v2.0.1), [v3.0.9](https://github.com/wal-g/wal-g/releases/tag/v3.0.9) | Tool for physical database backup and recovery.        | --> |

## Install

See the [documentation index](nix/docs/README.md) for installation instructions.

[![Docker](https://github.com/supabase/postgres/blob/develop/docs/img/docker.png)](nix/docs/docker.md)

<!-- ### Marketplace Images
TODO: find way to automate this
|   | Postgres & Extensions | PgBouncer | PostgREST | WAL-G |
|---|:---:|:---:|:---:|:---:|
| Supabase Postgres |  ✔️   | ❌    | ❌   |  ✔️   |
| Supabase Postgres: PgBouncer Bundle  |  ✔️   |  ✔️  | ❌    |   ✔️ |
| Supabase Postgres: PostgREST Bundle |  ✔️   |  ❌  |  ✔️   |   ✔️ |
| Supabase Postgres: Complete Bundle |  ✔️  |  ✔️   | ✔️   | ✔️   |

#### Availability
|   | AWS ARM | AWS x86 | Digital Ocean x86 |
|---|:---:|:---:|:---:|
| Supabase Postgres | Coming Soon | Coming Soon | Coming Soon |
| Supabase Postgres: PgBouncer Bundle  | Coming Soon | Coming Soon | Coming Soon |
| Supabase Postgres: PostgREST Bundle | Coming Soon | Coming Soon | Coming Soon |
| Supabase Postgres: Complete Bundle | Coming Soon | Coming Soon | Coming Soon |

``` -->

## Motivation

- Make it fast and simple to get started with Postgres.
- Show off a few of Postgres' most exciting features.
- This is the same build we offer at [Supabase](https://supabase.io).
- Open a github issue if you have a feature request

## License

[The PostgreSQL License](https://opensource.org/licenses/postgresql). We realize that licensing is tricky since we are bundling all the various plugins. If we have infringed on any license, let us know and we will make the necessary changes (or remove that extension from this repo).

## Sponsors

We are building the features of Firebase using enterprise-grade, open source products. We support existing communities wherever possible, and if the products don’t exist we build them and open source them ourselves.

[![New Sponsor](https://user-images.githubusercontent.com/10214025/90518111-e74bbb00-e198-11ea-8f88-c9e3c1aa4b5b.png)](https://github.com/sponsors/supabase)
