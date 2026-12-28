{
  lib,
  stdenv,
  writeShellApplication,
  writeText,
  jq,
  # Full packages used in the plain Docker images
  psql_15,
  psql_17,
  psql_orioledb-17,
  # Slim packages used in the multigres image
  psql_17_slim,
  psql_orioledb-17_slim,
  # Groonga is also installed in images
  supabase-groonga,
  # Also installed in the multigres image
  pg-backrest,
  pg-activity,
  pgctld,
  # Test runner
  docker-image-test,
}:

let
  root = ../..;

  # Bundle all source files that are copied into Docker images or used to test them
  dockerSources = stdenv.mkDerivation {
    name = "docker-image-sources";
    src = lib.fileset.toSource {
      inherit root;
      fileset = lib.fileset.unions [
        # Dockerfiles
        (root + "/Dockerfile-15")
        (root + "/Dockerfile-17")
        (root + "/Dockerfile-orioledb-17")
        (root + "/Dockerfile-multigres")

        # PostgreSQL configuration files (copied into images)
        (root + "/ansible/files/postgresql_config")
        (root + "/ansible/files/pgbouncer_config")
        (root + "/ansible/files/stat_extension.sql")
        (root + "/ansible/files/postgresql_extension_custom_scripts")
        (root + "/ansible/files/walg_helper_scripts")
        (root + "/ansible/files/pgsodium_getkey_urandom.sh.j2")

        # pgctld config templates + wrapper script (copied into the multigres image)
        (root + "/docker/pgctld")

        # Database migrations (copied into images)
        (root + "/migrations/db")

        # Test inputs read from the checkout, and the workflow that runs them
        (root + "/nix/tests")
        (root + "/audit-specs/baselines/docker")
        (root + "/.github/workflows/docker-image-test.yml")
      ];
    };

    phases = [
      "unpackPhase"
      "installPhase"
    ];
    installPhase = ''
      mkdir -p $out
      cp -r . $out/
    '';
  };

  # Create a manifest of all package store paths
  # This ensures the hash changes when any package changes
  packageManifest = writeText "docker-image-packages-manifest" ''
    # Full PostgreSQL packages installed in the plain Docker images
    psql_15=${psql_15}
    psql_17=${psql_17}
    psql_orioledb-17=${psql_orioledb-17}

    # Slim PostgreSQL packages installed in the multigres image
    psql_17_slim=${psql_17_slim}
    psql_orioledb-17_slim=${psql_orioledb-17_slim}

    # Groonga (installed in all images)
    supabase-groonga=${supabase-groonga}

    # Other packages installed in the multigres image
    pg-backrest=${pg-backrest}
    pg-activity=${pg-activity}
    pgctld=${pgctld}

    # Test runner
    docker-image-test=${docker-image-test}
  '';

  # Combined derivation that depends on both sources and packages
  dockerImageInputs = stdenv.mkDerivation {
    name = "docker-image-inputs";

    # No source needed - we just create a manifest
    dontUnpack = true;

    # These are the actual dependencies that affect the hash
    buildInputs = [
      dockerSources
      psql_15
      psql_17
      psql_orioledb-17
      psql_17_slim
      psql_orioledb-17_slim
      supabase-groonga
    ];

    installPhase = ''
      mkdir -p $out

      # Include source files reference
      echo "sources=${dockerSources}" > $out/manifest

      # Include package manifest
      cat ${packageManifest} >> $out/manifest

      # Create a combined hash from all inputs
      echo "" >> $out/manifest
      echo "# Combined input paths:" >> $out/manifest
      echo "${dockerSources}" >> $out/manifest
      echo "${psql_15}" >> $out/manifest
      echo "${psql_17}" >> $out/manifest
      echo "${psql_orioledb-17}" >> $out/manifest
      echo "${psql_17_slim}" >> $out/manifest
      echo "${psql_orioledb-17_slim}" >> $out/manifest
      echo "${supabase-groonga}" >> $out/manifest
    '';
  };
in
writeShellApplication {
  name = "docker-image-inputs-hash";

  runtimeInputs = [ jq ];

  text = ''
    set -euo pipefail

    DOCKER_INPUTS="${dockerImageInputs}"
    INPUT_HASH=$(basename "$DOCKER_INPUTS" | cut -d- -f1)

    case "''${1:-hash}" in
      hash)
        echo "$INPUT_HASH"
        ;;
      path)
        echo "$DOCKER_INPUTS"
        ;;
      manifest)
        cat "$DOCKER_INPUTS/manifest"
        ;;
      json)
        jq -n \
          --arg hash "$INPUT_HASH" \
          --arg path "$DOCKER_INPUTS" \
          --arg sources "${dockerSources}" \
          --arg psql_15 "${psql_15}" \
          --arg psql_17 "${psql_17}" \
          --arg psql_orioledb_17 "${psql_orioledb-17}" \
          --arg psql_17_slim "${psql_17_slim}" \
          --arg psql_orioledb_17_slim "${psql_orioledb-17_slim}" \
          --arg supabase_groonga "${supabase-groonga}" \
          '{
            hash: $hash,
            path: $path,
            sources: $sources,
            packages: {
              psql_15: $psql_15,
              psql_17: $psql_17,
              "psql_orioledb-17": $psql_orioledb_17,
              psql_17_slim: $psql_17_slim,
              "psql_orioledb-17_slim": $psql_orioledb_17_slim,
              "supabase-groonga": $supabase_groonga
            }
          }'
        ;;
      *)
        echo "Usage: docker-image-inputs-hash [hash|path|manifest|json]" >&2
        exit 1
        ;;
    esac
  '';

  meta = {
    description = "Get the content hash of all Docker image inputs";
    longDescription = ''
      This package tracks all inputs that affect Docker image builds:
      - Source files: Dockerfiles, configs, migrations, tests, test workflow
      - Nix packages: psql_*, psql_*_slim, supabase-groonga, pg-backrest,
        pg-activity, pgctld, docker-image-test

      The hash changes when ANY of these change, including transitive
      dependencies of the Nix packages.

      Usage:
        docker-image-inputs-hash hash      # Get just the hash
        docker-image-inputs-hash path      # Get the Nix store path
        docker-image-inputs-hash manifest  # Show all tracked inputs
        docker-image-inputs-hash json      # Get detailed JSON output
    '';
  };
}
