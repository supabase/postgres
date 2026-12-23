# Pieces shared by docker-image-nix.nix and docker-image-nix-multigres.nix
{
  lib,
  dockerTools,
  buildEnv,
  runCommand,
  bash,
  coreutils,
  findutils,
  gawk,
  gnugrep,
  gnused,
  curl,
  tzdata,
  strace,
  gdb,
  perf,
  procps,
  less,
  lsof,
  iproute2,
}:
let
  root = ../..;
  cfg = root + "/ansible/files/postgresql_config";
in
{
  inherit root;

  seconds = n: n * 1000000000;

  baseContents = [
    dockerTools.binSh
    dockerTools.usrBinEnv
    dockerTools.caCertificates
    bash
    coreutils
    findutils
    gawk
    gnugrep
    gnused
    curl
  ];

  # extra layer of the -debug image variants; psql and the pg_* client tools are already in the profile
  debugContents = [
    strace
    gdb
    perf
    procps
    less
    lsof
    iproute2
  ];

  mkProfile =
    name: paths:
    buildEnv {
      inherit name paths;
      pathsToLink = [
        "/bin"
        "/lib"
        "/share"
      ];
    };

  mkPasswd =
    { postgresUid, postgresGid }:
    runCommand "passwd-group" { } ''
      mkdir -p $out/etc
      cat > $out/etc/passwd <<'EOF'
      root:x:0:0:root:/root:/bin/bash
      postgres:x:${toString postgresUid}:${toString postgresGid}:postgres:/var/lib/postgresql:/bin/bash
      wal-g:x:101:102:wal-g:/home/wal-g:/bin/bash
      EOF
      cat > $out/etc/group <<'EOF'
      root:x:0:
      postgres:x:${toString postgresGid}:
      wal-g:x:102:postgres
      EOF
      # glibc defaults to DNS before /etc/hosts without this file
      cat > $out/etc/nsswitch.conf <<'EOF'
      passwd: files
      group: files
      hosts: files dns
      EOF
    '';

  # copies the shared Postgres config files into $out; $pgconf is set for the caller
  configSnippet =
    { logging, isOrioledb }:
    ''
      mkdir -p $out/etc/postgresql $out/etc/postgresql-custom
      cp ${cfg}/postgresql.conf.j2 $out/etc/postgresql/postgresql.conf
      cp ${cfg}/pg_hba.conf.j2 $out/etc/postgresql/pg_hba.conf
      cp ${cfg}/pg_ident.conf.j2 $out/etc/postgresql/pg_ident.conf
      cp ${cfg}/${logging} $out/etc/postgresql/logging.conf
      cp -r ${cfg}/conf.d $out/etc/postgresql-custom/conf.d
      cp ${cfg}/supautils.conf.j2 $out/etc/postgresql-custom/supautils.conf
      cp -r ${
        root + "/ansible/files/postgresql_extension_custom_scripts"
      } $out/etc/postgresql-custom/extension-custom-scripts
      cp ${cfg}/custom_walg.conf $out/etc/postgresql-custom/wal-g.conf
      cp ${cfg}/custom_read_replica.conf $out/etc/postgresql-custom/read-replica.conf
      chmod -R u+w $out
      pgconf=$out/etc/postgresql/postgresql.conf
      echo "pgsodium.getkey_script= '/usr/lib/postgresql/bin/pgsodium_getkey.sh'" >> $pgconf
      echo "vault.getkey_script= '/usr/lib/postgresql/bin/pgsodium_getkey.sh'" >> $pgconf
      ${lib.optionalString isOrioledb ''
        sed -i "/shared_preload_libraries/ s|'|'orioledb,|" $pgconf
        echo "default_table_access_method = 'orioledb'" >> $pgconf
      ''}
    '';

  supautilsSed =
    isOrioledb:
    "s/ timescaledb,//g; s/ plv8,//g${lib.optionalString isOrioledb "; s/ postgis,//g; s/ pgrouting,//g"}";

  # $d is the init directory; glibc en_US.UTF-8 globbing would run 00-pre-init.sql late, musl sorts by byte
  initdbSnippet =
    { isOrioledb }:
    ''
      d=$out/docker-entrypoint-initdb.d
      mkdir -p $d
      cp -r ${root + "/migrations/db"}/. $d/
      chmod -R u+w $d
      mkdir -p $d/init-scripts $d/migrations
      sed -i \
        -e 's|^\([[:space:]]*for sql in \)\("$db"/[a-z-]*/\*\.sql\); do|\1$(LC_ALL=C ls -d \2); do|' \
        $d/migrate.sh
      [ "$(grep -c 'LC_ALL=C ls -d' $d/migrate.sh)" = 2 ]
      cp ${
        root + "/ansible/files/pgbouncer_config/pgbouncer_auth_schema.sql"
      } $d/init-scripts/00-schema.sql
      cp ${root + "/ansible/files/stat_extension.sql"} $d/migrations/00-extension.sql
      ${lib.optionalString isOrioledb ''
        printf 'SET ROLE supabase_admin;\nCREATE EXTENSION orioledb;\nRESET ROLE;\n' > $d/init-scripts/00-pre-init.sql
      ''}
    '';

  fakeRootBase =
    {
      profile,
      sbom,
      extraDirs ? "",
    }:
    ''
      set -eu
      mkdir -p nix/var/nix/profiles usr/lib/postgresql/bin usr/lib/postgresql/share/postgresql \
        usr/share/postgresql/extension usr/local/bin var/lib/postgresql/data run/postgresql \
        usr/lib/groonga usr/bin root tmp ${extraDirs}
      # as on Alpine; libpq defaults to /run/postgresql
      ln -s ../run var/run
      chmod 1777 tmp
      ln -s ${profile} nix/var/nix/profiles/default
      mkdir -p usr/share/sbom
      cp ${sbom} usr/share/sbom/sbom.cdx.json

      for f in ${profile}/bin/*; do ln -sf "$f" usr/lib/postgresql/bin/ ; ln -sf "$f" usr/bin/; done
      ln -sf ${profile}/share/postgresql/* usr/lib/postgresql/share/postgresql/
      for e in ${profile}/share/postgresql/*; do
        [ "$(basename "$e")" = extension ] || ln -sf "$e" usr/share/postgresql/
      done
      ln -sf ${profile}/share/postgresql/extension/* usr/share/postgresql/extension/
      ln -sf ${profile}/lib/groonga/plugins usr/lib/groonga/plugins
      install -m 0755 ${
        root + "/ansible/files/pgsodium_getkey_urandom.sh.j2"
      } usr/lib/postgresql/bin/pgsodium_getkey.sh
      ln -s /usr/lib/postgresql/bin/pgsodium_getkey.sh usr/share/postgresql/extension/pgsodium_getkey
    '';

  commonConfig =
    {
      psql,
      sourceRev,
      nixpkgsRev,
    }:
    {
      Labels = {
        "org.opencontainers.image.source" = "https://github.com/supabase/postgres";
        "org.opencontainers.image.revision" = sourceRev;
        "org.opencontainers.image.version" = lib.removePrefix "postgresql-and-plugins-" psql.name;
        "org.supabase.nixpkgs.revision" = nixpkgsRev;
      };
      ExposedPorts."5432/tcp" = { };
      StopSignal = "SIGINT";
    };

  initdbArgsEnv = "POSTGRES_INITDB_ARGS=--allow-group-access --locale-provider=icu --encoding=UTF-8 --icu-locale=en_US.UTF-8";

  commonEnv = [
    "PATH=/nix/var/nix/profiles/default/bin:/usr/lib/postgresql/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    "PGDATA=/var/lib/postgresql/data"
    "POSTGRES_HOST=/var/run/postgresql"
    "POSTGRES_USER=supabase_admin"
    "POSTGRES_DB=postgres"
    "GRN_PLUGINS_DIR=/usr/lib/groonga/plugins"
    "LOCALE_ARCHIVE=/nix/var/nix/profiles/default/lib/locale/locale-archive"
    "TZDIR=${tzdata}/share/zoneinfo"
    "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
  ];
}
