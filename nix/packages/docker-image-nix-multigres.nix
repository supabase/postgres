# Multigres images (pgctld, pgBackRest, slim Postgres)
{
  lib,
  runCommand,
  dockerTools,
  procps,
  openssh,
  glibcLocalesUtf8,
  psql,
  supabase-groonga,
  pg-backrest,
  pg-activity,
  pgctld,
  common,
  mkSbom,
  postgresUid ? 100,
  postgresGid ? 101,
  sourceRev,
  nixpkgsRev,
  version, # "17" | "orioledb-17"
  debug ? false, # add common.debugContents and tag the image "multigres-<version>-debug"
}:
let
  inherit (common) root;
  isOrioledb = version == "orioledb-17";
  template = if isOrioledb then "orioledb-postgresql.conf.tmpl" else "postgresql.conf.tmpl";

  profile = common.mkProfile "multigres-postgres-profile" [
    psql
    pg-backrest
    pg-activity
    pgctld
    supabase-groonga
    glibcLocalesUtf8
  ];

  files = runCommand "multigres-files-${version}" { } ''
    ${common.configSnippet {
      logging = "postgresql-jsonlog.conf";
      inherit isOrioledb;
    }}
    mkdir -p $out/etc/pgctld-custom
    cp ${root + "/docker/pgctld/${template}"} $out/etc/pgctld-custom/${template}
    chmod -R u+w $out
    sed -i \
      -e "s|#unix_socket_directories = '/tmp'|unix_socket_directories = '/var/run/postgresql'|g" \
      -e "s|#session_preload_libraries = '''|session_preload_libraries = 'supautils'|g" \
      -e "s|#include = '/etc/postgresql-custom/supautils.conf'|include = '/etc/postgresql-custom/supautils.conf'|g" \
      -e "s/ timescaledb,//g" \
      -e "s/ pgsodium,//g" \
      -e "s/db_user_namespace = off/#db_user_namespace = off/g" \
      -e "s|^data_directory |#data_directory |g" \
      $pgconf
    sed -i '${common.supautilsSed isOrioledb}' $out/etc/postgresql-custom/supautils.conf

    ${common.initdbSnippet { inherit isOrioledb; }}
    mkdir -p $d/multigres-init.d
    cp ${root + "/docker/pgctld/multigres-roles.sql"} $d/multigres-roles.sql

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

  imageContents = [
    (common.mkPasswd { inherit postgresUid postgresGid; })
    procps
    openssh
  ]
  ++ common.baseContents
  ++ lib.optionals debug common.debugContents;

  sbom = mkSbom {
    name = "supabase-postgres-nix-multigres-${version}${lib.optionalString debug "-debug"}";
    roots = imageContents ++ [ profile ];
  };
in
dockerTools.streamLayeredImage {
  name = "supabase-postgres-nix";
  tag = "multigres-${version}${lib.optionalString debug "-debug"}";
  maxLayers = 100;

  contents = imageContents;

  fakeRootCommands = ''
    ${common.fakeRootBase {
      inherit profile sbom;
      extraDirs = "var/log/postgresql";
    }}
    cp -r ${files}/. .
    chmod -R u+w etc docker-entrypoint-initdb.d
    install -m 0755 ${root + "/docker/pgctld/pgctld-wrapper.sh"} usr/local/bin/pgctld

    chown -R ${toString postgresUid}:${toString postgresGid} etc/postgresql etc/postgresql-custom usr/lib/postgresql usr/share/postgresql \
      var/lib/postgresql var/log/postgresql run/postgresql docker-entrypoint-initdb.d/multigres-roles.sql \
      docker-entrypoint-initdb.d/multigres-init.d${lib.optionalString isOrioledb " docker-entrypoint-initdb.d/init-scripts/00-pre-init.sql"}
    chmod 2755 var/lib/postgresql var/lib/postgresql/data
  '';

  config = common.commonConfig { inherit psql sourceRev nixpkgsRev; } // {
    User = "postgres";
    Entrypoint = [ "tail" ];
    Cmd = [
      "-f"
      "/dev/null"
    ];
    Healthcheck = {
      Test = [
        "CMD-SHELL"
        "pg_isready -U postgres -h localhost || true"
      ];
      Interval = common.seconds 30;
      Timeout = common.seconds 5;
      StartPeriod = common.seconds 10;
      Retries = 3;
    };
    Env =
      common.commonEnv
      ++ [
        common.initdbArgsEnv
        "POSTGRES_CONFIG_TEMPLATE_PATH=/etc/pgctld-custom/${template}"
        "POSTGRES_INITDB_SQL_DIRS=supabase_admin:/docker-entrypoint-initdb.d/multigres-init.d"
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
