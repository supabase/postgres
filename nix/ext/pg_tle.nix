{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  flex,
  openssl,
  libkrb5,
  mkMultiVersionExtension,
}:
let
  pname = "pg_tle";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pg_tle packageName=aws/pg_tle extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "1.4.0";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      nativeBuildInputs = [ flex ];
      buildInputs = [
        openssl
        postgresql
        libkrb5
      ];

      src = fetchFromGitHub {
        owner = "aws";
        repo = pname;
        rev = "refs/tags/v${version}";
        inherit (versionData) hash;
      };

      makeFlags = [ "FLEX=flex" ];

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        if test -f ${pname}--${version}.sql; then
          cp ${pname}--${version}.sql $out/share/postgresql/extension
        fi

        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Framework for 'Trusted Language Extensions' in PostgreSQL";
        homepage = "https://github.com/aws/${pname}";
        license = licenses.postgresql;
        inherit (postgresql.meta) platforms;
      };
    };

  installUpgradeScripts = ''
    cp *.sql $ext
  '';

  passthru.defaultSettings = {
    shared_preload_libraries = [ "pg_tle" ];
  };
}
