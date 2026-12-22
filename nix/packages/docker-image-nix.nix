# Nix-built equivalent of Dockerfile-{15,17,orioledb-17}; load with
# `$(nix build .#docker-image-nix-17 --no-link --print-out-paths) | docker load`
{
  lib,
  dockerTools,
  buildEnv,
  runCommand,
  fetchurl,
  bash,
  coreutils,
  findutils,
  gawk,
  gnugrep,
  gnused,
  curl,
  su-exec,
  tzdata,
  glibcLocalesUtf8,
  psql,
  supabase-groonga,
  mkSbom,
  postgresUid ? 100,
  postgresGid ? 101,
  sourceRev,
  nixpkgsRev,
  version, # "15" | "17" | "orioledb-17"
}:
let
  root = ../..;
  isOrioledb = version == "orioledb-17";
  isPg15 = version == "15";

  # upstream docker-library entrypoint, gosu -> su-exec as in the Dockerfiles
  entrypoint =
    let
      upstream = fetchurl {
        url = "https://raw.githubusercontent.com/docker-library/postgres/6edb0a8c4def40c371514b34aef9037ec82d9110/17/alpine3.23/docker-entrypoint.sh";
        hash = "sha256-Gm/1aMecuEfP/EFysiofUBzvBQAbCwl1H0gyNoP7ZKI=";
      };
    in
    runCommand "docker-entrypoint.sh" { } ''
      sed 's/exec gosu postgres/exec su-exec postgres/' ${upstream} > $out
      ! grep -q gosu $out
      chmod 0755 $out
    '';

  profile = buildEnv {
    name = "supabase-postgres-profile";
    paths = [
      psql
      supabase-groonga
      glibcLocalesUtf8
    ];
    pathsToLink = [
      "/bin"
      "/lib"
      "/share"
    ];
  };

  passwd = runCommand "passwd-group" { } ''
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
  '';

  pgConfig = runCommand "supabase-postgres-config-${version}" { } ''
    cfg=${root + "/ansible/files/postgresql_config"}
    mkdir -p $out/etc/postgresql $out/etc/postgresql-custom
    cp $cfg/postgresql.conf.j2 $out/etc/postgresql/postgresql.conf
    cp $cfg/pg_hba.conf.j2 $out/etc/postgresql/pg_hba.conf
    cp $cfg/pg_ident.conf.j2 $out/etc/postgresql/pg_ident.conf
    cp $cfg/postgresql-stdout-log.conf $out/etc/postgresql/logging.conf
    cp -r $cfg/conf.d $out/etc/postgresql-custom/conf.d
    cp $cfg/supautils.conf.j2 $out/etc/postgresql-custom/supautils.conf
    cp -r ${
      root + "/ansible/files/postgresql_extension_custom_scripts"
    } $out/etc/postgresql-custom/extension-custom-scripts
    cp $cfg/custom_walg.conf $out/etc/postgresql-custom/wal-g.conf
    cp $cfg/custom_read_replica.conf $out/etc/postgresql-custom/read-replica.conf
    chmod -R u+w $out

    pgconf=$out/etc/postgresql/postgresql.conf
    sed -i \
      -e "s|#unix_socket_directories = '/tmp'|unix_socket_directories = '/var/run/postgresql'|g" \
      -e "s|#session_preload_libraries = '''|session_preload_libraries = 'supautils'|g" \
      -e "s|#include = '/etc/postgresql-custom/supautils.conf'|include = '/etc/postgresql-custom/supautils.conf'|g" \
      -e "s|#include = '/etc/postgresql-custom/wal-g.conf'|include = '/etc/postgresql-custom/wal-g.conf'|g" \
      $pgconf
    echo "pgsodium.getkey_script= '/usr/lib/postgresql/bin/pgsodium_getkey.sh'" >> $pgconf
    echo "vault.getkey_script= '/usr/lib/postgresql/bin/pgsodium_getkey.sh'" >> $pgconf
    ${lib.optionalString (!isPg15) ''
      sed -i 's/ timescaledb,//g;' $pgconf
      sed -i 's/db_user_namespace = off/#db_user_namespace = off/g;' $pgconf
      sed -i 's/^#summarize_wal = off/summarize_wal = on/' $pgconf
      sed -i 's/ timescaledb,//g; s/ plv8,//g${lib.optionalString isOrioledb "; s/ postgis,//g; s/ pgrouting,//g"}' $out/etc/postgresql-custom/supautils.conf
    ''}
    ${lib.optionalString isOrioledb ''
      sed -i $pgconf \
        -e "/shared_preload_libraries/ s|'|'orioledb,|" \
        -e "\$ a default_table_access_method = 'orioledb'" \
        -e "\$ a output_plugin_libraries = 'pgoutput, test_decoding, wal2json'"
    ''}
  '';

  initdb = runCommand "supabase-initdb-${version}" { } ''
    mkdir -p $out/docker-entrypoint-initdb.d
    cp -r ${root + "/migrations/db"}/. $out/docker-entrypoint-initdb.d/
    chmod -R u+w $out
    mkdir -p $out/docker-entrypoint-initdb.d/init-scripts $out/docker-entrypoint-initdb.d/migrations
    # glibc en_US.UTF-8 globbing would run 00-pre-init.sql late; musl sorts by byte
    sed -i \
      -e 's|^\([[:space:]]*for sql in \)\("$db"/[a-z-]*/\*\.sql\); do|\1$(LC_ALL=C ls -d \2); do|' \
      $out/docker-entrypoint-initdb.d/migrate.sh
    [ "$(grep -c 'LC_ALL=C ls -d' $out/docker-entrypoint-initdb.d/migrate.sh)" = 2 ]
    cp ${
      root + "/ansible/files/pgbouncer_config/pgbouncer_auth_schema.sql"
    } $out/docker-entrypoint-initdb.d/init-scripts/00-schema.sql
    cp ${
      root + "/ansible/files/stat_extension.sql"
    } $out/docker-entrypoint-initdb.d/migrations/00-extension.sql
    ${lib.optionalString isOrioledb ''
      printf 'SET ROLE supabase_admin;\nCREATE EXTENSION orioledb;\nRESET ROLE;\n' > $out/docker-entrypoint-initdb.d/init-scripts/00-pre-init.sql
    ''}
  '';

  seconds = n: n * 1000000000;

  imageContents = [
    passwd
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
    su-exec
  ];

  sbom = mkSbom {
    name = "supabase-postgres-nix-${version}";
    roots = imageContents ++ [ profile ];
  };
in
dockerTools.streamLayeredImage {
  name = "supabase-postgres-nix";
  tag = version;
  maxLayers = 100;

  contents = imageContents;

  fakeRootCommands = ''
    set -eu
    mkdir -p nix/var/nix/profiles usr/lib/postgresql/bin usr/lib/postgresql/share/postgresql \
      usr/share/postgresql/extension usr/local/bin var/lib/postgresql/data run/postgresql \
      usr/lib/groonga home/postgres root tmp
    # as on Alpine; libpq defaults to /run/postgresql
    ln -s ../run var/run
    chmod 1777 tmp
    ln -s ${profile} nix/var/nix/profiles/default
    mkdir -p usr/share/sbom
    cp ${sbom} usr/share/sbom/sbom.cdx.json

    for f in ${profile}/bin/*; do ln -sf "$f" usr/lib/postgresql/bin/; done
    ln -sf ${profile}/share/postgresql/* usr/lib/postgresql/share/postgresql/
    for e in ${profile}/share/postgresql/*; do
      [ "$(basename "$e")" = extension ] || ln -sf "$e" usr/share/postgresql/
    done
    ln -sf ${profile}/share/postgresql/extension/* usr/share/postgresql/extension/
    ln -sf ${profile}/lib/groonga/plugins usr/lib/groonga/plugins

    cp -r ${pgConfig}/etc/. etc/
    cp -r ${initdb}/docker-entrypoint-initdb.d .
    # store files are read-only
    chmod -R u+w etc/postgresql etc/postgresql-custom docker-entrypoint-initdb.d
    install -m 0755 ${entrypoint} usr/local/bin/docker-entrypoint.sh
    install -m 0755 ${
      root + "/ansible/files/pgsodium_getkey_urandom.sh.j2"
    } usr/lib/postgresql/bin/pgsodium_getkey.sh
    ln -s /usr/lib/postgresql/bin/pgsodium_getkey.sh usr/share/postgresql/extension/pgsodium_getkey
    install -m 0644 ${
      root + "/ansible/files/walg_helper_scripts/wal_fetch.sh"
    } home/postgres/wal_fetch.sh
    install -m 0644 ${
      root + "/ansible/files/walg_helper_scripts/wal_change_ownership.sh"
    } root/wal_change_ownership.sh

    chown -R ${toString postgresUid}:${toString postgresGid} etc/postgresql etc/postgresql-custom usr/lib/postgresql usr/share/postgresql \
      var/lib/postgresql run/postgresql home/postgres docker-entrypoint-initdb.d
  '';

  config = {
    Labels = {
      "org.opencontainers.image.source" = "https://github.com/supabase/postgres";
      "org.opencontainers.image.revision" = sourceRev;
      "org.opencontainers.image.version" = lib.removePrefix "postgresql-and-plugins-" psql.name;
      "org.supabase.nixpkgs.revision" = nixpkgsRev;
    };
    Entrypoint = [ "docker-entrypoint.sh" ];
    Cmd = [
      "postgres"
      "-D"
      "/etc/postgresql"
    ];
    ExposedPorts."5432/tcp" = { };
    StopSignal = "SIGINT";
    Healthcheck = {
      Test = [
        "CMD-SHELL"
        "pg_isready -U postgres -h localhost"
      ];
      Interval = seconds 2;
      Timeout = seconds 2;
      Retries = 10;
    };
    Env = [
      "PATH=/nix/var/nix/profiles/default/bin:/usr/lib/postgresql/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
      "PGDATA=/var/lib/postgresql/data"
      "POSTGRES_HOST=/var/run/postgresql"
      "POSTGRES_USER=supabase_admin"
      "POSTGRES_DB=postgres"
      "LANG=en_US.UTF-8"
      "LANGUAGE=en_US:en"
      "LC_ALL=en_US.UTF-8"
      "GRN_PLUGINS_DIR=/usr/lib/groonga/plugins"
      "LOCALE_ARCHIVE=/nix/var/nix/profiles/default/lib/locale/locale-archive"
      "TZDIR=${tzdata}/share/zoneinfo"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
    ]
    ++
      lib.optional (!isPg15)
        "POSTGRES_INITDB_ARGS=--allow-group-access --locale-provider=icu --encoding=UTF-8 --icu-locale=en_US.UTF-8";
  };
}
