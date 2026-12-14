{
  lib,
  stdenv,
  fetchurl,
  pkg-config,
  postgresql,
  msgpack-c,
  mecab,
  makeWrapper,
  xxHash,
  supabase-groonga,
  mecab-naist-jdic,
  mkMultiVersionExtension,
}:
let
  pname = "pgroonga";

  # List of C extensions to be included in the build
  cExtensions = [
    "pgroonga"
    "pgroonga_database"
  ];

  # Build function for individual versions
  build =
    version: hash:
    stdenv.mkDerivation rec {
      inherit pname version;

      src = fetchurl {
        url = "https://packages.groonga.org/source/${pname}/${pname}-${version}.tar.gz";
        inherit hash;
      };
      nativeBuildInputs = [
        pkg-config
        makeWrapper
      ];

      buildInputs = [
        postgresql
        msgpack-c
        supabase-groonga
        mecab
      ]
      ++ lib.optionals stdenv.isDarwin [ xxHash ];

      propagatedBuildInputs = [
        supabase-groonga
        mecab-naist-jdic
      ];
      configureFlags = [
        "--with-mecab=${mecab}"
        "--enable-mecab"
        "--with-groonga=${supabase-groonga}"
        "--with-groonga-plugin-dir=${supabase-groonga}/lib/groonga/plugins"
      ];

      makeFlags = [
        "HAVE_MSGPACK=1"
        "MSGPACK_PACKAGE_NAME=msgpack-c"
        "HAVE_MECAB=1"
      ];

      NIX_CFLAGS_COMPILE = lib.optionalString stdenv.isDarwin (
        builtins.concatStringsSep " " [
          "-Wno-error=incompatible-function-pointer-types"
          "-Wno-error=format"
          "-Wno-format"
          "-I${supabase-groonga}/include/groonga"
          "-I${xxHash}/include"
          "-DPGRN_VERSION=\"${version}\""
        ]
      );

      preConfigure = ''
        export GROONGA_LIBS="-L${supabase-groonga}/lib -lgroonga"
        export GROONGA_CFLAGS="-I${supabase-groonga}/include"
        export MECAB_CONFIG="${mecab}/bin/mecab-config"
        export MECAB_DICDIR="${mecab-naist-jdic}/lib/mecab/dic/naist-jdic"
        ${lib.optionalString stdenv.isDarwin ''
          export CPPFLAGS="-I${supabase-groonga}/include/groonga -I${xxHash}/include -DPGRN_VERSION=\"${version}\""
          export CFLAGS="-I${supabase-groonga}/include/groonga -I${xxHash}/include -DPGRN_VERSION=\"${version}\""
          export PG_CPPFLAGS="-Wno-error=incompatible-function-pointer-types -Wno-error=format"
        ''}
      '';

      installPhase = ''
        runHook preInstall

        mkdir -p $out/{lib,share/postgresql/extension}

        for ext in ${lib.concatStringsSep " " cExtensions}; do
          # Install shared library with version suffix
          mv $ext${postgresql.dlSuffix} $out/lib/$ext-${version}${postgresql.dlSuffix}

          # Create version-specific control file
          sed -e "/^default_version =/d" \
              -e "s|^module_pathname = .*|module_pathname = '\$libdir/$ext'|" \
            $ext.control > $out/share/postgresql/extension/$ext--${version}.control

          # Copy SQL file to install the specific version
          cp data/$ext--${version}.sql $out/share/postgresql/extension

          # Create versioned control file with modified module path
          sed -e "/^default_version =/d" \
              -e "s|^module_pathname = .*|module_pathname = '\$libdir/$ext'|" \
            $ext.control > $out/share/postgresql/extension/$ext--${version}.control

        done
      '';

      meta = with lib; {
        description = "A PostgreSQL extension to use Groonga as the index";
        longDescription = ''
          PGroonga is a PostgreSQL extension to use Groonga as the index.
          PostgreSQL supports full text search against languages that use only alphabet and digit.
          It means that PostgreSQL doesn't support full text search against Japanese, Chinese and so on.
          You can use super fast full text search feature against all languages by installing PGroonga into your PostgreSQL.
        '';
        homepage = "https://pgroonga.github.io/";
        changelog = "https://github.com/pgroonga/pgroonga/releases/tag/${version}";
        license = licenses.postgresql;
        inherit (postgresql.meta) platforms;
      };
    };
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pgroonga packageName=pgroonga/pgroonga
  upstreamLatestVersion = "3.2.5";

  build = version: versionData: build version versionData.hash;

  libraries = cExtensions;

  installUpgradeScripts = ''
    for name in ${lib.concatStringsSep " " cExtensions}; do
      cp data/$name--*--*.sql $ext
    done
  '';
}
