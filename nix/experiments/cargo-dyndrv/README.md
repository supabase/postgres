# Experiment: per-crate pgrx builds with cargo-dyndrv

Status: draft, not for merge. Tracks an experiment, not a feature.

Problem: `buildPgrxExtension` wraps `rustPlatform.buildRustPackage`, so every
extension version is one derivation and any change rebuilds the whole crate
graph. Earlier attempts: crane (supabase/postgres#1974, closed), sccache in CI
(supabase/postgres#2001, open).

Idea: build each crate as its own derivation with
[cargo-dyndrv](https://github.com/obsidiansystems/cargo-dyndrv). It needs the
`ca-derivations` and `dynamic-derivations` Nix features and a git build of Nix
(until Nix 2.36).

## Method

Count rebuilt derivations instead of timing CI. Scenarios, run against the
`buildRustPackage` baseline and the experiment on one machine:

| id | change | measure |
|----|--------|---------|
| S0 | cold build | CPU seconds from build logs |
| S1 | one-line source edit in the extension | `nix build --dry-run` rebuild count |
| S2 | one crate bumped in Cargo.lock | rebuild count |
| S3 | next extension version, same rustc | rebuild count |
| S4 | rustc bump | rebuild count |
| S5 | second extension sharing crates | rebuild count |

CI is used once, at the end, to confirm S0 on a runner. All other commits on
this branch carry `[skip ci]`.

## Log

| date | step | result |
|------|------|--------|
| 2026-12-17 | `lock_overlap.py`: crate overlap between consecutive wrappers versions | see below |
| 2026-12-17 | `cargo build --unit-graph` for pg_jsonschema 0.3.3 (pg15, macOS, host rustc 1.99.1) | 180 units, 21 build-script runs, 5 proc macros, 2 roots |
| 2026-12-17 | Feasibility on macOS | blocked: Lix has no dynamic-derivations, cargo-dyndrv README says macOS unlikely to work (issue #1). Needs Linux plus git Nix. |
| 2026-12-17 | Docker (OrbStack, aarch64-linux) with Nix 2.36.1 plus ca-derivations and dynamic-derivations | cargo-dyndrv builds. Needs a `nix daemon` socket, `NIX_REMOTE=unix:///nix/var/nix/daemon-socket/socket` (a bare `daemon` value breaks it), `CC` and `CXX`. |
| 2026-12-17 | cargo-dyndrv on pg_jsonschema 0.3.3 | Blocker 1: rejects `crate-type = ["cdylib", "lib"]` (one crate type per unit), so every pgrx extension needs a workaround. With `["cdylib"]` and `--lib` it emits per-crate derivations and builds them until `pgrx-pg-sys`. Blocker 2: that build script fails with `$PGRX_HOME does not exist`, so it needs an `extern.json` entry (PGRX_HOME with config.toml, pg_config, libclang). |
| 2026-12-17 | `extern.json` for `pgrx-pg-sys` (PGRX_PG_CONFIG_PATH, LIBCLANG_PATH, BINDGEN_EXTRA_CLANG_ARGS, SKIP_BINDING_REWRITE; inputs from `nix path-info -r`) | Blocker 2 solved: bindgen runs and `pgrx-pg-sys` compiles. `PGRX_HOME` is not needed when `PGRX_PG_CONFIG_PATH` is set. |
| 2026-12-17 | Old crates fail with `heapless`, `zerocopy`, `base64` lint errors on rustc 1.99.1 | Blocker 3: cargo-dyndrv passes no `--cap-lints`, which cargo does for registry crates. Fixed by `container/cargo-dyndrv.patch` (5 lines). Worth upstreaming. |
| 2026-12-17 | `pgrx` 0.12.6 crate (the last dependency) | Blocker 4, open: 8 errors, `pg_sys::list_nth_cell` not found. `pgrx/src/list.rs` compiles `old_list` whenever feature `cshim` is on, and it needs the cshim binding for `list_nth_cell`. Setting `PGRX_PG_SYS_SKIP_BINDING_REWRITE=1` did not change it. Not yet understood; look at how `pgrx-pg-sys` emits cshim bindings and whether the build script's `cargo:` outputs or OUT_DIR contents reach the lib unit. |
| 2026-12-17 | Blocker 4 root cause and fix | cargo-dyndrv set `CARGO_FEATURE_*` to an empty string, cargo sets `1`. `pgrx-bindgen` compares `CARGO_FEATURE_CSHIM == "1"`, so the cshim (static inline wrappers such as `list_nth_cell`) was never generated. Fixed in `container/cargo-dyndrv.patch`. |
| 2026-12-17 | Blockers 5 and 6 | cargo-dyndrv only exposed `lib` and `proc-macro` crates as `--extern`, so `pgrx` (declared `rlib`) was invisible to `pg_jsonschema`. Also a `cdylib` needs `.rlib` externs, not `.rmeta`. Both fixed in the same patch. |
| 2026-12-17 | **pg_jsonschema 0.3.3 (pg15) builds end to end with cargo-dyndrv** | Output `libpg_jsonschema.so` (about 69 MB, profile not yet matched to the real build). Four patches to cargo-dyndrv (cap-lints, feature env, rlib extern, cdylib rlib), `cdylib`-only crate type, and one `extern.json` entry. |
| 2026-12-17 | S1, one-line source edit, rebuilt derivations | 1 (the extension crate only). Two edits in a row: 1 and 1. Baseline `buildRustPackage` rebuilds the whole crate graph, 180 units. Baseline count not yet measured on this machine. |

### Crate overlap (2026-12-17, develop at 4fdbe476)

Share of third-party crates (name, version, source) identical to the previous
version. Upper bound: a changed crate also invalidates its dependents.
With today's rust pins, a per-crate cache is useless on 6 of 17 transitions
(rustc changed), although 87 to 100 percent of crates are shared on most of
them. One pinned rustc would make nearly all of them hit.

Run: `nix shell nixpkgs#python3 -c python3 -I nix/experiments/cargo-dyndrv/lock_overlap.py`

## Next

1. Measure the `buildRustPackage` baseline in the same container for S0 and S1.
2. Decide how to handle `cdylib` plus `lib` (check `cargo pgrx package` and schema generation) (patch cargo-dyndrv or build `cdylib` only) and check `cargo pgrx package`.
3. Run S2 to S5 (dependency bump, version bump, rustc bump, second extension).
4. Decide: continue, switch to nix-cargo-unit, or drop.
