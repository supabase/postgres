# Adding a new extension package

!!! tip "Understanding the Module System"
To see how packages are organized and how `ourExtensions` fits into flake-parts, see [Nix tree structure](./nix-directory-structure.md).

## Pre-packaging steps

1. Install Nix with the [official installer](https://nix.dev/install-nix)
2. Create a branch off of `develop`

## C/C++ postgres extensions

If you are creating a C/C++ extension, the pattern found in https://github.com/supabase/postgres/blob/develop/nix/ext/pgvector.nix will work well.

```
{ lib, stdenv, fetchFromGitHub, postgresql }:

stdenv.mkDerivation rec {
  pname = "vector";
  version = "0.7.4";

  buildInputs = [ postgresql ];

  src = fetchFromGitHub {
    owner = "pgvector";
    repo = "pgvector";
    rev = "refs/tags/v${version}";
    hash = "sha256-qwPaguQUdDHV8q6GDneLq5MuhVroPizpbqt7f08gKJI=";
  };

  installPhase = ''
    mkdir -p $out/{lib,share/postgresql/extension}

    cp *.so      $out/lib
    cp sql/*.sql $out/share/postgresql/extension
    cp *.control $out/share/postgresql/extension
  '';

  meta = with lib; {
    description = "Open-source vector similarity search for Postgres";
    homepage = "https://github.com/${src.owner}/${src.repo}";
    platforms = postgresql.meta.platforms;
    license = licenses.postgresql;
  };
}
```

This uses `stdenv.mkDerivation` which is a general nix builder for C and C++ projects (and others). It can auto detect the Makefile, and attempt to use it. _**It's a good practice to not have steps in the Makefile of your project that try to deal with OS specific system paths, or make calls out to the internet, as Nix cannot use these steps to build your project.**_

Your build should produce all of the sql and control files needed for the install phase.

Set `pname` to the name Postgres knows the extension by: the name of its `.control` file, or of its library if it has no `.control` file.
It is often not the repo name: pgvector builds `vector`, and pg_plan_filter builds `plan_filter`.

1. Once you have created this file, you can add it to `nix/ext/<yourname>.nix` and edit `nix/packages/postgres.nix` and add it to the `ourExtensions` list.
2. `git add .` as nix uses git to track changes
3. In your package file, temporarily empty the `hash = "sha256<...>=";` to `hash = "";` and save and `git add .`
4. Run `nix build .#psql_15.exts.<yourname>` to try to trigger a build, nix will print the calculated sha256 value that you can add back the the `hash` variable, save the file again, and re-run `nix build .#psql_15.exts.<yourname>`.
5. Add any needed migrations into the `supabase/postgres` migrations directory.
6. You can then run tests locally to verify that the update of the package succeeded.
7. Now it's ready for PR review!

## Extensions written in Rust that use `buildPgrxExtension` builder

Extensions like:

- https://github.com/supabase/postgres/blob/develop/nix/ext/wrappers/default.nix
- https://github.com/supabase/postgres/blob/develop/nix/ext/pg_graphql/default.nix
- https://github.com/supabase/postgres/blob/develop/nix/ext/pg_jsonschema/default.nix

Are written in Rust, built with `cargo`, and need to use https://github.com/pgcentralfoundation/pgrx to build the extension.

We in turn have a special nix package `builder` which is sourced from `nixpkgs` and called `buildPgrxExtension`

A simple example is found in `pg_jsonschema`

```
{ lib, stdenv, fetchFromGitHub, postgresql, buildPgrxExtension_0_11_3, cargo }:

buildPgrxExtension_0_11_3 rec {
  pname = "pg_jsonschema";
  version = "0.3.1";
  inherit postgresql;

  src = fetchFromGitHub {
    owner = "supabase";
    repo = pname;
    rev = "v${version}";
    hash = "sha256-YdKpOEiDIz60xE7C+EzpYjBcH0HabnDbtZl23CYls6g=";
  };

  nativeBuildInputs = [ cargo ];
  buildInputs = [ postgresql ];
  # update the following array when the pg_jsonschema version is updated
  # required to ensure that extensions update scripts from previous versions are generated

  previousVersions = ["0.3.0" "0.2.0" "0.1.4" "0.1.4" "0.1.2" "0.1.1" "0.1.0"];
  CARGO="${cargo}/bin/cargo";
  env = lib.optionalAttrs stdenv.isDarwin {
    POSTGRES_LIB = "${postgresql}/lib";
    RUSTFLAGS = "-C link-arg=-undefined -C link-arg=dynamic_lookup";
  };
  cargoHash = "sha256-VcS+efMDppofuFW2zNrhhsbC28By3lYekDFquHPta2g=";

  # FIXME (aseipp): testsuite tries to write files into /nix/store; we'll have
  # to fix this a bit later.
  doCheck = false;

  preBuild = ''
    echo "Processing git tags..."
    echo '${builtins.concatStringsSep "," previousVersions}' | sed 's/,/\n/g' > git_tags.txt
  '';

  postInstall = ''
    echo "Creating SQL files for previous versions..."
    current_version="${version}"
    sql_file="$out/share/postgresql/extension/pg_jsonschema--$current_version.sql"

    if [ -f "$sql_file" ]; then
      while read -r previous_version; do
        if [ "$(printf '%s\n' "$previous_version" "$current_version" | sort -V | head -n1)" = "$previous_version" ] && [ "$previous_version" != "$current_version" ]; then
          new_file="$out/share/postgresql/extension/pg_jsonschema--$previous_version--$current_version.sql"
          echo "Creating $new_file"
          cp "$sql_file" "$new_file"
        fi
      done < git_tags.txt
    else
      echo "Warning: $sql_file not found"
    fi
    rm git_tags.txt
  '';


  meta = with lib; {
    description = "JSON Schema Validation for PostgreSQL";
    homepage = "https://github.com/supabase/${pname}";
    platforms = postgresql.meta.platforms;
    license = licenses.postgresql;
  };
}
```

The pgrx version and Rust toolchain are pinned per extension version in `nix/cargo-pgrx/versions.json`. See [Creating a new pgrx extension](./creating-pgrx-extension.md) and [Updating pgrx extensions](./updating-pgrx-extensions.md).

A few things about `buildPgrxExtension`:

- It doesn't support `buildPhase`, `installPhase` and those are implemented directly in the builder already
- It mostly just allows `cargo build` to do it's thing, but you may need to set env vars for the build process as seen above
- It calculates a special `cargoHash` that will be generated after the first in `src` is generated, when running `nix build .#psql_15.exts.<yourname>` to build the extension

## Multi-version extensions

Most of our extensions build several versions side by side.
Their versions and hashes live in `nix/ext/versions.json`, and `nix/ext/pgvector.nix` is a good file to copy.
For such an extension:

1. Use the extension's `pname` as its key in `versions.json`, and look it up with `.${pname}`:

   ```nix
   allVersions = (builtins.fromJSON (builtins.readFile ./versions.json)).${pname};
   ```

2. Add an `upstreamLatestVersion` with a `# renovate:` comment, so Renovate opens a PR when upstream tags a new release.
   Set it to the newest version in `versions.json`.
   Add `depType=no-wait` at the end of the comment if the extension is one of ours, so Renovate doesn't wait 7 days after a release.

   ```nix
   # renovate: datasource=github-tags depName=vector packageName=pgvector/pgvector extractVersion=^v(?<version>.+)$
   upstreamLatestVersion = "0.8.2";
   ```

3. Check that the two agree, at the start of the file's final expression:

   ```nix
   in
   assert import ./check-upstream-version.nix { inherit lib; } {
     inherit pname upstreamLatestVersion;
   };
   ```

See [Renovate Updates](./update-extension.md#renovate-updates) for how the Renovate PRs work.

### Removing a version

Think twice before deleting an entry from `versions.json`.
Postgres records the installed version of each extension per database in `pg_extension.extversion`.
A database keeps that version until someone runs `ALTER EXTENSION ... UPDATE`, so projects can be on an older version for a long time.

If the version is gone from the build, the files for it are gone too: its SQL scripts, its upgrade scripts and, for extensions with a C module, its versioned library.
Such a database can then no longer load or update the extension.
For example, `timescaledb` loads `$libdir/timescaledb-<extversion>` through its loader, so a missing `timescaledb-<version>.so` fails when a database on that version loads it.

Before you remove a version:

- Check that no project is still on it, not only the newest versions you test with.
- Check that the upgrade path from every remaining version to the latest still works.
- Keep the entry when unsure. An old version only costs build time and image size.

## Post Nix derivation release steps

1. You can add and run tests as described in https://github.com/supabase/postgres/blob/develop/nix/docs/adding-tests.md
2. You can add the package and name and version to `ansible/vars.yml` it is not necessary to add the sha256 hash here, as the package is already built and cached in our release process before these vars are ever run.
3. to check that all your files will land in the overall build correctly, you can run `nix build .#psql_15.bin` on your machine, and check in `result/bin, result/lib, result/share/postgresql/*` and you should see your lib, .control and sql files there.
4. You can also run `nix run .#start-server 15` and in a new terminal window run `nix run .#start-client -- --version 15` and try to `CREATE EXTENSION <yourname>` and work with it there
5. Check that your extension works with the `pg_upgrade` process (TODO documentation forthcoming)
6. Now you are ready to PR the extension
7. From here, the release process should typically take care of the rest.
