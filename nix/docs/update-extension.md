# Update an existing nix extension

## Overview

There are two types of extension package structures in our codebase:

1. **Old structure (deprecated)**: Extensions like `supautils.nix` that directly define a single version in the nix expression for the package
2. **New structure (current standard)**: Extensions that load multiple versions from `nix/ext/versions.json`

Most extensions now use the new structure, which supports multiple versions via the `versions.json` file. The instructions below cover both approaches.

---

## Renovate Updates

Renovate opens a PR when upstream tags a new release of most extensions in `versions.json`.
You don't need to add those versions by hand.

Each of these extensions has an `upstreamLatestVersion` in its `.nix` file, with a `# renovate:` comment above it:

```nix
# renovate: datasource=github-tags depName=vector packageName=pgvector/pgvector extractVersion=^v(?<version>.+)$
upstreamLatestVersion = "0.8.2";
```

Renovate bumps `upstreamLatestVersion`.
Then the `renovate-rehash` workflow runs `nix run .#rehash`, which adds the new release to `versions.json`:

- The new entry is a copy of the entry for the old release, so it keeps its PostgreSQL majors, patches, and `pgrx`/`rust` versions.
- `rev` and `revision` get the new release in place of the old one.
- The source hash is fetched, and for pgrx extensions `pgrx` is read from the release's `Cargo.lock`.
- If `pgrx` changed, `rust` is set to a version that `nix/cargo-pgrx/versions.json` lists for it.
  If that pgrx version is not listed there yet, rehash fails.
  Add it as described in [Updating cargo-pgrx Extensions](./updating-pgrx-extensions.md), then run rehash again.
- Some extensions key an entry by its SQL version, like `2.8`, and keep the release, like `2.8.11`, in `revision`.
  A new release with the same SQL version updates that entry in place.

To do the same locally, commit the `upstreamLatestVersion` change and run:

```bash
BASE_REF=develop nix run .#rehash -- nix/ext/pgvector.nix
```

Each extension asserts that `upstreamLatestVersion` matches the newest version in `versions.json` (see `nix/ext/check-upstream-version.nix`).
If you add a version to `versions.json` by hand, bump `upstreamLatestVersion` too, or the extension won't evaluate.

An extension's `pname` must be its key in `versions.json`.
That is how `rehash` finds the entry for the `.nix` file Renovate changed.

Not every extension is tracked.
`pg_hashids`, `pgjwt`, and `pg_plan_filter` build a commit, not a release.
`wal2json` tags look like `wal2json_2_6`, which Renovate can't turn into a version.
`timescaledb` is only built for PostgreSQL 15.
Update these by hand as described below.

---

## Adding a Version to an Extension (New Structure - Recommended)

The new structure uses `nix/ext/versions.json` to manage multiple versions of extensions. Extensions that use this structure typically load their versions dynamically using code like:

```nix
allVersions = (builtins.fromJSON (builtins.readFile ./versions.json)).${pname};
```

For most extensions, Renovate adds new versions for you (see [Renovate Updates](#renovate-updates)).
If you add a version by hand and it is the newest one, also set `upstreamLatestVersion` in the extension's `.nix` file to it.
For an extension keyed by its SQL version, set it to the release in `revision`.
Otherwise the extension won't evaluate.

### For Typical Extensions (e.g., http, pg_net, pgsodium, postgis, vector)

These extensions use `stdenv.mkDerivation` and require only basic fields in `versions.json`.

1. **Create a branch off of `develop`**

2. **Update `nix/ext/versions.json`** - Add a new version entry for your extension:

   ```json
   "extension_name": {
     "x.y.z": {
       "postgresql": ["15", "17"],
       "hash": ""
     }
   }
   ```

   Fields:
   - `"x.y.z"`: The version number (e.g., `"1.6.1"`)
   - `"postgresql"`: List of PostgreSQL major versions this extension supports (e.g., `["15", "17"]`)
   - `"hash"`: Initially set to `""` (we'll calculate this next)
   - `"rev"` (optional): Some extensions use a specific git rev/tag (e.g., `"v1.6.4"`)
   - `"patches"` (optional): Array of patch files if needed (e.g., `["pg_cron-1.3.1-pg15.patch"]`)

3. **Calculate the hash** - Run a nix build to get the correct hash:

   ```bash
   nix build .#psql_15.exts.extension_name -L
   ```

   Nix will fail and print the correct hash. Copy it and update the `hash` field in `versions.json`.

4. **Re-run the build** to verify:

   ```bash
   nix build .#psql_15.exts.extension_name -L
   ```

5. **Add any needed migrations** into the `supabase/postgres` migrations directory

6. **Update `ansible/vars.yml`** with the new version as usual

7. **Run tests locally** to verify the update succeeded:

   ```bash
   nix flake check -L
   ```

   This will:
   - Build all extension versions
   - Run all test suites
   - Verify package integrity
   - Check for any breaking changes

8. **Ready for PR review**

9. **Once approved**: If you want the change in a release, bump the version in `ansible/postgres_release.yml` prior to merging

### For Rust/pgrx Extensions (e.g., wrappers, pg_jsonschema, pg_graphql)

These extensions use `mkPgrxExtension` and require additional Rust and pgrx version information.

1. **Create a branch off of `develop`**

2. **Update `nix/ext/versions.json`** - Add a new version entry with Rust/pgrx fields:

   ```json
   "extension_name": {
     "x.y.z": {
       "postgresql": ["15", "17"],
       "hash": "",
       "pgrx": "0.12.6",
       "rust": "1.81.0"
     }
   }
   ```

   Fields:
   - `"x.y.z"`: The version number
   - `"postgresql"`: List of PostgreSQL major versions supported
   - `"hash"`: Initially set to `""` (calculate in next step)
   - `"pgrx"`: pgrx version (check the extension's Cargo.toml or use the current standard version)
   - `"rust"`: Rust toolchain version (check the extension's requirements or use current standard)

3. **Calculate the hash**:

   ```bash
   nix build .#psql_15.exts.extension_name -L
   ```

   Nix build will fail and print the correct hash. Update the `hash` field in `versions.json`.

   If needed, you can access the extension name by running the command `nix flake show`

4. **Update `previouslyPackagedVersions`** in the extension's `default.nix` file:

   For pgrx extensions, you need to add the previous version to the `previouslyPackagedVersions` list. For example, in `nix/ext/wrappers/default.nix`:

   ```nix
   previouslyPackagedVersions = [
     "0.5.3"  # ← Add the old version here when adding 0.5.4
     "0.5.2"
     # ... other versions
   ];
   ```

   This ensures that migration paths are created for users upgrading from older versions.

5. **Re-run the build** to verify:

   ```bash
   nix build .#psql_15.exts.extension_name -L
   ```

6. **Add any needed migrations** into the `supabase/postgres` migrations directory

7. **Update `ansible/vars.yml`** with the new version

8. **Run full test suite**:

   ```bash
   nix flake check -L
   ```

   For pgrx extensions, this will also verify that migration paths work correctly.

9. **Ready for PR review**

10. **Once approved**: Bump `ansible/postgres_release.yml` if releasing

> **Need to update pgrx or Rust versions?** See [Updating cargo-pgrx Extensions](./updating-pgrx-extensions.md) for the complete guide covering pgrx version updates, Rust toolchain updates (including `nix flake update rust-overlay`), and troubleshooting.

---

## Updating an Extension (Old Structure - Deprecated)

**Note**: This structure is being phased out. New extensions should use the `versions.json` approach above.

For extensions like `supautils.nix` that haven't been migrated to the new structure yet:

1. **Create a branch off of `develop`**

2. **Update the version** directly in the `.nix` file:

   ```nix
   version = "3.0.0";  # Update this
   ```

3. **Temporarily clear the hash**:

   ```nix
   hash = "";  # Clear this temporarily
   ```

   Save the file and stage it: `git add .`

4. **Calculate the hash**:

   ```bash
   nix build .#psql_15.exts.supautils -L
   ```

   Nix will print the calculated sha256 value.

5. **Update the hash** with the calculated value:

   ```nix
   hash = "sha256-EKKjNZQf7HwP/MxpHoPtbEtwXk+wO241GoXVcXpDMFs=";
   ```

6. **Re-run the build**:

   ```bash
   nix build .#psql_15.exts.supautils -L
   ```

7. **Add migrations** as needed

8. **Update `ansible/vars.yml`**

9. **Run tests**:

   ```bash
   nix flake check -L
   ```

10. **PR review and merge** (bump `ansible/postgres_release.yml` if releasing)

---

## Understanding `nix flake check -L`

The `nix flake check -L` command is your primary local testing tool:

- **`-L`**: Shows full build logs (useful for debugging failures)
- **What it checks**:
  - All extension builds for all supported PostgreSQL versions
  - Extension test suites
  - Package structure integrity
  - Migration path validity (for multi-version extensions)
  - Integration tests

**Tip**: Run this locally before creating a PR to catch issues early.

---

## Troubleshooting

**Hash mismatch errors**: Make sure you're building with an empty hash first (`hash = "";`), then copy the exact hash from the error output.

**Build failures**: Check that:

- PostgreSQL versions in `versions.json` are correct
- For pgrx extensions: Rust and pgrx versions are compatible
- All required dependencies are listed

**Test failures**: Run with `-L` flag to see detailed logs:

```bash
nix flake check -L 2>&1 | tee build.log
```
