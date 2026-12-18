{
  pkgs,
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  libuv,
  makeWrapper,
  switch-ext-version,
  curl,
  latestOnly ? false,
}:

let
  pname = "pg_net";

  # renovate: datasource=github-tags depName=pg_net packageName=supabase/pg_net extractVersion=^v(?<version>.+)$ depType=no-wait
  upstreamLatestVersion = "0.20.4";
  build =
    version: hash: rev:
    stdenv.mkDerivation rec {
      inherit pname version;

      buildInputs = [
        curl
        postgresql
      ]
      ++ lib.optional (version == "0.6") libuv;

      src = fetchFromGitHub {
        owner = "supabase";
        repo = pname;
        inherit rev hash;
      };

      buildPhase = ''
        ${lib.optionalString (lib.versionOlder version "0.20.4") ''
          export NIX_CFLAGS_COMPILE="$NIX_CFLAGS_COMPILE -DCURL_DISABLE_TYPECHECK"
        ''}
        make PG_CONFIG=${postgresql}/bin/pg_config
      '';

      postPatch =
        lib.optionalString (version == "0.6") ''
          # handle collision with pg_net 0.10.0
          rm sql/pg_net--0.2--0.3.sql
          rm sql/pg_net--0.4--0.5.sql
          rm sql/pg_net--0.5.1--0.6.sql
        ''
        + lib.optionalString (version == "0.7.1") ''
          # handle collision with pg_net 0.10.0
          rm sql/pg_net--0.5.1--0.6.sql
        '';

      env.NIX_CFLAGS_COMPILE =
        if (lib.versionOlder version "0.19.1") then
          "-Wno-error"
        else if
          (
            builtins.elem version [
              "0.19.5"
              "0.20.0"
            ]
            && stdenv.isDarwin
          )
        then
          # Fix for dangling pointer warning on darwin with newer clang
          # 0.19.5: src/core.c:177, 0.20.0: src/core.c:317
          "-Wno-error=dangling-assignment"
        else
          "";

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install versioned library
        install -Dm755 ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        if [ -f sql/${pname}.sql ]; then
          cp sql/${pname}.sql $out/share/postgresql/extension/${pname}--${version}.sql
        elif [ -f sql/${pname}--${version}.sql ]; then
          cp sql/${pname}--${version}.sql $out/share/postgresql/extension/${pname}--${version}.sql
        else
          # From 1.0.0 pg_net has no install script for its own version, only the one for 0.1 and
          # the update scripts. Postgres would run those one after the other, so join them the
          # same way. Installing them as they are would collide with the 0.1 package.
          step=0.1
          cat sql/${pname}--$step.sql > $out/share/postgresql/extension/${pname}--${version}.sql
          while [ "$step" != "${version}" ]; do
            update=$(ls sql/${pname}--$step--*.sql)
            cat "$update" >> $out/share/postgresql/extension/${pname}--${version}.sql
            step=''${update##*--}
            step=''${step%.sql}
          done
        fi

        # Install upgrade scripts
        find . -name '${pname}--*--*.sql' -exec install -Dm644 {} $out/share/postgresql/extension/ \;

        # Create versioned control file with modified module path
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Async networking for Postgres";
        homepage = "https://github.com/supabase/pg_net";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };
  allVersions = (builtins.fromJSON (builtins.readFile ./versions.json)).${pname};
  # Filter out versions that don't work on current platform
  platformFilteredVersions = lib.filterAttrs (
    name: _:
    # Exclude 0.11.0 on macOS due to epoll.h dependency
    !(stdenv.isDarwin && name == "0.11.0")
  ) allVersions;
  supportedVersions = lib.filterAttrs (
    _: value: builtins.elem (lib.versions.major postgresql.version) value.postgresql
  ) platformFilteredVersions;
  versions = lib.naturalSort (lib.attrNames supportedVersions);
  latestVersion = lib.last versions;
  versionsToUse =
    if latestOnly then
      { "${latestVersion}" = supportedVersions.${latestVersion}; }
    else
      supportedVersions;
  # A version is built from its tag, unless versions.json names another rev.
  buildVersion = name: value: build name value.hash (value.rev or "refs/tags/v${name}");
  packages = builtins.attrValues (lib.mapAttrs buildVersion versionsToUse);
  versionsBuilt = if latestOnly then [ latestVersion ] else versions;
  numberOfVersionsBuilt = builtins.length versionsBuilt;
in
assert import ./check-upstream-version.nix { inherit lib; } {
  inherit pname upstreamLatestVersion;
};
pkgs.buildEnv {
  name = pname;
  paths = packages;
  nativeBuildInputs = [ makeWrapper ];
  pathsToLink = [
    "/lib"
    "/share/postgresql/extension"
  ];
  postBuild = ''
    {
      echo "default_version = '${latestVersion}'"
      cat $out/share/postgresql/extension/${pname}--${latestVersion}.control
    } > $out/share/postgresql/extension/${pname}.control
    ln -sfn ${pname}-${latestVersion}${postgresql.dlSuffix} $out/lib/${pname}${postgresql.dlSuffix}


    # checks
    (set -x
       test "$(ls -A $out/lib/${pname}*${postgresql.dlSuffix} | wc -l)" = "${
         toString (numberOfVersionsBuilt + 1)
       }"
    )

    makeWrapper ${lib.getExe switch-ext-version} $out/bin/switch_pg_net_version \
      --prefix EXT_WRAPPER : "$out" --prefix EXT_NAME : "${pname}"
  '';

  passthru = {
    perVersion = lib.mapAttrs buildVersion versionsToUse;
    versions = versionsBuilt;
    numberOfVersions = numberOfVersionsBuilt;
    inherit pname latestOnly;
    hasBackgroundWorker = true;
    defaultSettings = {
      shared_preload_libraries = [ "pg_net" ];
    };
    version =
      if latestOnly then
        latestVersion
      else
        "multi-" + lib.concatStringsSep "-" (map (v: lib.replaceStrings [ "." ] [ "-" ] v) versions);
  };
}
