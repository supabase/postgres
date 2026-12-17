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

### Crate overlap (2026-12-17, develop at 4fdbe476)

Share of third-party crates (name, version, source) identical to the previous
version. Upper bound: a changed crate also invalidates its dependents.
With today's rust pins, a per-crate cache is useless on 6 of 17 transitions
(rustc changed), although 87 to 100 percent of crates are shared on most of
them. One pinned rustc would make nearly all of them hit.

Run: `nix shell nixpkgs#python3 -c python3 -I nix/experiments/cargo-dyndrv/lock_overlap.py`

## Next

1. Build `pg_jsonschema` with cargo-dyndrv on a Linux host with git Nix.
2. Check `pgrx-pg-sys` (bindgen, `pg_config`) and `cargo pgrx package`.
3. Run S0 to S5 for baseline and experiment.
4. Decide: continue, switch to nix-cargo-unit, or drop.
