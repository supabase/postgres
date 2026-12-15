{
  lib,
  stdenv,
  fetchFromGitHub,
  libkrb5,
  openssl,
  postgresql,
  mkMultiVersionExtension,
}:
#adapted from https://github.com/NixOS/nixpkgs/blob/master/pkgs/servers/sql/postgresql/ext/pgaudit.nix
let
  pname = "pgaudit";

  # pgaudit has one release line per PostgreSQL major, so each major gets its own variable.
  # renovate: datasource=github-tags depName=pgaudit-pg15 packageName=pgaudit/pgaudit
  upstreamLatestVersionPg15 = "1.7.1";
  # renovate: datasource=github-tags depName=pgaudit-pg17 packageName=pgaudit/pgaudit
  upstreamLatestVersionPg17 = "17.1";

  # Build function for individual pgaudit versions
  build =
    version: hash:
    stdenv.mkDerivation {
      inherit pname version;

      src = fetchFromGitHub {
        owner = "pgaudit";
        repo = "pgaudit";
        rev = version;
        inherit hash;
      };

      buildInputs = [
        libkrb5
        openssl
        postgresql
      ];

      makeFlags = [ "USE_PGXS=1" ];

      postBuild =
        # The 1.7.0 tag calls itself 1.7, so name its scripts 1.7.0 like the other releases.
        lib.optionalString (version == "1.7.0") ''
          mv ${pname}--1.7.sql ${pname}--1.7.0.sql
        ''
        + lib.optionalString (version == "1.7.1") ''
          mv ${pname}--1.7--1.7.1.sql ${pname}--1.7.0--1.7.1.sql
        '';

      installPhase = ''
        runHook preInstall

        mkdir -p $out/{lib,share/postgresql/extension}

        # Install shared library with version suffix
        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        cp *.sql $out/share/postgresql/extension

        # Create version-specific control file pointing to versioned library
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        runHook postInstall
      '';

      meta = with lib; {
        description = "Open Source PostgreSQL Audit Logging";
        homepage = "https://github.com/pgaudit/pgaudit";
        changelog = "https://github.com/pgaudit/pgaudit/releases/tag/${source.version}";
        license = licenses.postgresql;
        inherit (postgresql.meta) platforms;
      };
    };
in
assert import ./check-upstream-version.nix { inherit lib; } {
  inherit pname;
  upstreamLatestVersion = upstreamLatestVersionPg15;
  postgresql = "15";
};
assert import ./check-upstream-version.nix { inherit lib; } {
  inherit pname;
  upstreamLatestVersion = upstreamLatestVersionPg17;
  postgresql = "17";
};
mkMultiVersionExtension {
  inherit pname;

  build = version: versionData: build version versionData.hash;

  # pgaudit's SQL is only its functions and their event triggers, so a full install script can upgrade any older version.
  # This also gives each PostgreSQL 15 release an upgrade to the first PostgreSQL 17 release, for pg_upgrade.
  synthesizeUpgrades = {
    preamble = ''
      DROP EVENT TRIGGER IF EXISTS pgaudit_ddl_command_end;
      DROP EVENT TRIGGER IF EXISTS pgaudit_sql_drop;
    '';
    # A database created from the 1.7.0 tag recorded its version as 1.7.
    extraVersions = [ "1.7" ];
  };

  passthru.defaultSettings = {
    shared_preload_libraries = "pgaudit";
  };
}
