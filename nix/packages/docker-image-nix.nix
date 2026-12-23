# Standard images (15, 17, orioledb-17); load with
# `$(nix build .#docker-image-nix-17 --no-link --print-out-paths) | docker load`
{
  lib,
  runCommand,
  dockerTools,
  fetchurl,
  su-exec,
  glibcLocalesUtf8,
  psql,
  supabase-groonga,
  common,
  mkSbom,
  postgresUid ? 100,
  postgresGid ? 101,
  sourceRev,
  nixpkgsRev,
  version, # "15" | "17" | "orioledb-17"
  debug ? false, # add common.debugContents and tag the image "<version>-debug"
}:
let
  inherit (common) root;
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

  profile = common.mkProfile "supabase-postgres-profile" [
    psql
    supabase-groonga
    glibcLocalesUtf8
  ];

  pgConfig = runCommand "supabase-postgres-config-${version}" { } ''
    ${common.configSnippet {
      logging = "postgresql-stdout-log.conf";
      inherit isOrioledb;
    }}
    sed -i \
      -e "s|#unix_socket_directories = '/tmp'|unix_socket_directories = '/var/run/postgresql'|g" \
      -e "s|#session_preload_libraries = '''|session_preload_libraries = 'supautils'|g" \
      -e "s|#include = '/etc/postgresql-custom/supautils.conf'|include = '/etc/postgresql-custom/supautils.conf'|g" \
      -e "s|#include = '/etc/postgresql-custom/wal-g.conf'|include = '/etc/postgresql-custom/wal-g.conf'|g" \
      $pgconf
    ${lib.optionalString (!isPg15) ''
      sed -i \
        -e 's/ timescaledb,//g' \
        -e 's/db_user_namespace = off/#db_user_namespace = off/g' \
        -e 's/^#summarize_wal = off/summarize_wal = on/' \
        $pgconf
      sed -i '${common.supautilsSed isOrioledb}' $out/etc/postgresql-custom/supautils.conf
    ''}
    ${lib.optionalString isOrioledb ''
      echo "output_plugin_libraries = 'pgoutput, test_decoding, wal2json'" >> $pgconf
    ''}
  '';

  initdb = runCommand "supabase-initdb-${version}" { } (common.initdbSnippet { inherit isOrioledb; });

  imageContents = [
    (common.mkPasswd { inherit postgresUid postgresGid; })
    su-exec
  ]
  ++ common.baseContents
  ++ lib.optionals debug common.debugContents;

  sbom = mkSbom {
    name = "supabase-postgres-nix-${version}${lib.optionalString debug "-debug"}";
    roots = imageContents ++ [ profile ];
  };
in
dockerTools.streamLayeredImage {
  name = "supabase-postgres-nix";
  tag = if debug then "${version}-debug" else version;
  maxLayers = 100;

  contents = imageContents;

  fakeRootCommands = ''
    ${common.fakeRootBase {
      inherit profile sbom;
      extraDirs = "home/postgres";
    }}
    cp -r ${pgConfig}/etc/. etc/
    cp -r ${initdb}/docker-entrypoint-initdb.d .
    # store files are read-only
    chmod -R u+w etc/postgresql etc/postgresql-custom docker-entrypoint-initdb.d
    install -m 0755 ${entrypoint} usr/local/bin/docker-entrypoint.sh
    install -m 0644 ${
      root + "/ansible/files/walg_helper_scripts/wal_fetch.sh"
    } home/postgres/wal_fetch.sh
    install -m 0644 ${
      root + "/ansible/files/walg_helper_scripts/wal_change_ownership.sh"
    } root/wal_change_ownership.sh

    chown -R ${toString postgresUid}:${toString postgresGid} etc/postgresql etc/postgresql-custom usr/lib/postgresql usr/share/postgresql \
      var/lib/postgresql run/postgresql home/postgres${lib.optionalString isOrioledb " docker-entrypoint-initdb.d/init-scripts/00-pre-init.sql"}
    chmod 2755 var/lib/postgresql var/lib/postgresql/data
  '';

  config = common.commonConfig { inherit psql sourceRev nixpkgsRev; } // {
    Entrypoint = [ "docker-entrypoint.sh" ];
    Cmd = [
      "postgres"
      "-D"
      "/etc/postgresql"
    ];
    Healthcheck = {
      Test = [
        "CMD-SHELL"
        "pg_isready -U postgres -h localhost"
      ];
      Interval = common.seconds 2;
      Timeout = common.seconds 2;
      Retries = 10;
    };
    Env =
      common.commonEnv
      ++ [
        "LANG=en_US.UTF-8"
        "LANGUAGE=en_US:en"
        "LC_ALL=en_US.UTF-8"
      ]
      ++ lib.optional (!isPg15) common.initdbArgsEnv;
  };
}
