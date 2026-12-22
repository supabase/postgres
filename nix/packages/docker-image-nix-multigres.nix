# Nix-built equivalent of the Dockerfile-multigres variants (pgctld, pgBackRest, slim Postgres)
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
  procps,
  openssh,
  tzdata,
  glibcLocalesUtf8,
  psql,
  supabase-groonga,
  pg-backrest,
  pg-activity,
  pgctld,
  mkSbom,
  postgresUid ? 100,
  postgresGid ? 101,
  sourceRev,
  nixpkgsRev,
  version, # "17" | "orioledb-17"
}:
let
  root = ../..;
  isOrioledb = version == "orioledb-17";
  template = if isOrioledb then "orioledb-postgresql.conf.tmpl" else "postgresql.conf.tmpl";

  profile = buildEnv {
    name = "multigres-postgres-profile";
    paths = [
      psql
      pg-backrest
      pg-activity
      pgctld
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

  files = runCommand "multigres-files-${version}" { } ''
    cfg=${root + "/ansible/files/postgresql_config"}
    mkdir -p $out/etc/postgresql $out/etc/postgresql-custom $out/etc/pgctld-custom
    cp $cfg/postgresql.conf.j2 $out/etc/postgresql/postgresql.conf
    cp $cfg/pg_hba.conf.j2 $out/etc/postgresql/pg_hba.conf
    cp $cfg/pg_ident.conf.j2 $out/etc/postgresql/pg_ident.conf
    cp $cfg/postgresql-jsonlog.conf $out/etc/postgresql/logging.conf
    cp -r $cfg/conf.d $out/etc/postgresql-custom/conf.d
    cp $cfg/supautils.conf.j2 $out/etc/postgresql-custom/supautils.conf
    cp -r ${
      root + "/ansible/files/postgresql_extension_custom_scripts"
    } $out/etc/postgresql-custom/extension-custom-scripts
    cp $cfg/custom_walg.conf $out/etc/postgresql-custom/wal-g.conf
    cp $cfg/custom_read_replica.conf $out/etc/postgresql-custom/read-replica.conf
    cp ${root + "/docker/pgctld/${template}"} $out/etc/pgctld-custom/${template}
    chmod -R u+w $out

    pgconf=$out/etc/postgresql/postgresql.conf
    sed -i \
      -e "s|#unix_socket_directories = '/tmp'|unix_socket_directories = '/var/run/postgresql'|g" \
      -e "s|#session_preload_libraries = '''|session_preload_libraries = 'supautils'|g" \
      -e "s|#include = '/etc/postgresql-custom/supautils.conf'|include = '/etc/postgresql-custom/supautils.conf'|g" \
      -e "s/ timescaledb,//g" \
      -e "s/ pgsodium,//g" \
      -e "s/db_user_namespace = off/#db_user_namespace = off/g" \
      -e "s|^data_directory |#data_directory |g" \
      $pgconf
    echo "pgsodium.getkey_script= '/usr/lib/postgresql/bin/pgsodium_getkey.sh'" >> $pgconf
    echo "vault.getkey_script= '/usr/lib/postgresql/bin/pgsodium_getkey.sh'" >> $pgconf
    sed -i 's/ timescaledb,//g; s/ plv8,//g${lib.optionalString isOrioledb "; s/ postgis,//g; s/ pgrouting,//g"}' $out/etc/postgresql-custom/supautils.conf
    ${lib.optionalString isOrioledb ''
      sed -i \
        -e "/shared_preload_libraries/ s|'|'orioledb,|" \
        -e "\$ a default_table_access_method = 'orioledb'" \
        $pgconf
    ''}

    d=$out/docker-entrypoint-initdb.d
    mkdir -p $d
    cp -r ${root + "/migrations/db"}/. $d/
    chmod -R u+w $d
    mkdir -p $d/init-scripts $d/migrations $d/multigres-init.d
    sed -i \
      -e 's|^\([[:space:]]*for sql in \)\("$db"/[a-z-]*/\*\.sql\); do|\1$(LC_ALL=C ls -d \2); do|' \
      $d/migrate.sh
    cp ${
      root + "/ansible/files/pgbouncer_config/pgbouncer_auth_schema.sql"
    } $d/init-scripts/00-schema.sql
    cp ${root + "/ansible/files/stat_extension.sql"} $d/migrations/00-extension.sql
    cp ${root + "/docker/pgctld/multigres-roles.sql"} $d/multigres-roles.sql
    ${lib.optionalString isOrioledb ''
      printf 'SET ROLE supabase_admin;\nCREATE EXTENSION orioledb;\nRESET ROLE;\n' > $d/init-scripts/00-pre-init.sql
    ''}

    export LC_ALL=C
    manifest=$d/multigres-init.d/00-multigres-init.sql
    {
      printf -- "-- Auto-generated: run init-scripts and migrations after initdb\n"
      printf '\\ir ../multigres-roles.sql\n'
      printf "ALTER DATABASE postgres OWNER TO postgres;\n\n"
      printf "SET SESSION AUTHORIZATION postgres;\n"
      for f in $(ls $d/init-scripts/*.sql | sort); do printf '\\ir ../init-scripts/%s\n' "$(basename "$f")"; done
      printf "\nRESET SESSION AUTHORIZATION;\n\n"
      for f in $(ls $d/migrations/*.sql | sort); do printf '\\ir ../migrations/%s\n' "$(basename "$f")"; done
      printf "\nRESET ALL;\n"
    } > $manifest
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
    procps
    openssh
  ];

  sbom = mkSbom {
    name = "supabase-postgres-nix-multigres-${version}";
    roots = imageContents ++ [ profile ];
  };
in
dockerTools.streamLayeredImage {
  name = "supabase-postgres-nix";
  tag = "multigres-${version}";
  maxLayers = 100;

  contents = imageContents;

  fakeRootCommands = ''
    set -eu
    mkdir -p nix/var/nix/profiles usr/lib/postgresql/bin usr/lib/postgresql/share/postgresql \
      usr/share/postgresql/extension usr/local/bin var/lib/postgresql/data run/postgresql \
      var/log/postgresql usr/lib/groonga home/postgres root tmp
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

    cp -r ${files}/. .
    chmod -R u+w etc docker-entrypoint-initdb.d
    install -m 0755 ${root + "/docker/pgctld/pgctld-wrapper.sh"} usr/local/bin/pgctld
    install -m 0755 ${
      root + "/ansible/files/pgsodium_getkey_urandom.sh.j2"
    } usr/lib/postgresql/bin/pgsodium_getkey.sh
    ln -s /usr/lib/postgresql/bin/pgsodium_getkey.sh usr/share/postgresql/extension/pgsodium_getkey

    chown -R ${toString postgresUid}:${toString postgresGid} etc/postgresql etc/postgresql-custom usr/lib/postgresql usr/share/postgresql \
      var/lib/postgresql var/log/postgresql run/postgresql home/postgres docker-entrypoint-initdb.d
  '';

  config = {
    Labels = {
      "org.opencontainers.image.source" = "https://github.com/supabase/postgres";
      "org.opencontainers.image.revision" = sourceRev;
      "org.opencontainers.image.version" = lib.removePrefix "postgresql-and-plugins-" psql.name;
      "org.supabase.nixpkgs.revision" = nixpkgsRev;
    };
    User = "postgres";
    Entrypoint = [ "tail" ];
    Cmd = [
      "-f"
      "/dev/null"
    ];
    ExposedPorts."5432/tcp" = { };
    StopSignal = "SIGINT";
    Healthcheck = {
      Test = [
        "CMD-SHELL"
        "pg_isready -U postgres -h localhost || true"
      ];
      Interval = seconds 30;
      Timeout = seconds 5;
      StartPeriod = seconds 10;
      Retries = 3;
    };
    Env = [
      "PATH=/nix/var/nix/profiles/default/bin:/usr/lib/postgresql/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
      "PGDATA=/var/lib/postgresql/data"
      "POSTGRES_HOST=/var/run/postgresql"
      "POSTGRES_USER=supabase_admin"
      "POSTGRES_DB=postgres"
      "POSTGRES_INITDB_ARGS=--allow-group-access --locale-provider=icu --encoding=UTF-8 --icu-locale=en_US.UTF-8"
      "GRN_PLUGINS_DIR=/usr/lib/groonga/plugins"
      "LOCALE_ARCHIVE=/nix/var/nix/profiles/default/lib/locale/locale-archive"
      "POSTGRES_CONFIG_TEMPLATE_PATH=/etc/pgctld-custom/${template}"
      "POSTGRES_INITDB_SQL_DIRS=supabase_admin:/docker-entrypoint-initdb.d/multigres-init.d"
      "TZDIR=${tzdata}/share/zoneinfo"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
    ]
    ++ (
      if isOrioledb then
        [
          "LANG=C"
          "LANGUAGE=C"
          "LC_ALL=C"
        ]
      else
        [
          "LANG=en_US.UTF-8"
          "LANGUAGE=en_US:en"
          "LC_ALL=en_US.UTF-8"
        ]
    );
  };
}
