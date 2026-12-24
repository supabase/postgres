{
  writeShellApplication,
  coreutils,
  diffutils,
  jq,
}:
# Reports config, runtime and extension differences between two loaded images; exits 0 unless --strict
writeShellApplication {
  name = "docker-image-compare";
  runtimeInputs = [
    coreutils
    diffutils
    jq
  ];
  text = ''
    STRICT=false
    if [[ "''${1:-}" == "--strict" ]]; then STRICT=true; shift; fi
    if [[ $# -ne 2 ]]; then
      echo "Usage: docker-image-compare [--strict] <dockerfile-image> <nix-image>" >&2
      exit 2
    fi
    # musl and glibc sort differently
    export LC_ALL=C
    A="$1"
    B="$2"
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    DIFFS=0
    # intended differences: Nix images set these, the Alpine images do not
    IGNORED_ENV='^(SSL_CERT_FILE|TZDIR)='

    cfg() { # image [jq-args...] jq-filter
      local img="$1"; shift
      docker image inspect "$img" | jq -S "$@"
    }

    compare() { # label file-a file-b
      if diff -u --label "dockerfile" --label "nix" "$2" "$3" > "$WORK/d"; then
        echo "[same] $1"
      else
        echo "[DIFF] $1"
        sed 's/^/    /' "$WORK/d"
        DIFFS=$((DIFFS + 1))
      fi
    }

    for pair in "a:$A" "b:$B"; do
      tag="''${pair%%:*}"; img="''${pair#*:}"
      cfg "$img" '.[0].Config | {User, Entrypoint, Cmd, ExposedPorts, StopSignal,
        WorkingDir: (if (.WorkingDir // "") == "" then "/" else .WorkingDir end),
        Healthcheck: (.Healthcheck // null)}' > "$WORK/$tag.config"
      # shellcheck disable=SC2016
      cfg "$img" --arg re "$IGNORED_ENV" '[.[0].Config.Env[] | select(test($re) | not)] | sort' > "$WORK/$tag.env"
      cfg "$img" '.[0] | {Os: .Os, Architecture: .Architecture}' > "$WORK/$tag.platform"
    done
    compare "platform" "$WORK/a.platform" "$WORK/b.platform"
    compare "config (user/entrypoint/cmd/ports/healthcheck/stopsignal)" "$WORK/a.config" "$WORK/b.config"
    compare "env (excluding SSL_CERT_FILE, TZDIR)" "$WORK/a.env" "$WORK/b.env"

    probe() { # image outfile
      docker run --rm --entrypoint sh "$1" -c '
        export LC_ALL=C
        pg_config --version 2>/dev/null || postgres --version
        echo "--- id postgres"; id postgres | sed -e "s/groups=.*//"; id -Gn postgres | tr " " "\n" | sort -u
        echo "--- id wal-g"; id wal-g | sed -e "s/groups=.*//"; id -Gn wal-g | tr " " "\n" | sort -u
        echo "--- extension control files"
        ls /nix/var/nix/profiles/default/share/postgresql/extension/*.control 2>/dev/null \
          | xargs -n1 basename | sort
        echo "--- extension upgrade scripts"
        ls /nix/var/nix/profiles/default/share/postgresql/extension/ | grep -E -- "--.*[.]sql$" | sort
        echo "--- key paths"
        for p in /etc/postgresql/postgresql.conf /etc/postgresql/pg_hba.conf \
          /etc/postgresql-custom/supautils.conf /etc/postgresql-custom/wal-g.conf \
          /usr/lib/postgresql/bin/pgsodium_getkey.sh /usr/local/bin/docker-entrypoint.sh \
          /usr/local/bin/pgctld \
          /etc/nsswitch.conf /usr/bin/postgres /usr/bin/psql /usr/bin/pgbackrest \
          /docker-entrypoint-initdb.d/init-scripts/00-schema.sql \
          /docker-entrypoint-initdb.d/migrations/00-extension.sql \
          /var/lib/postgresql/data /var/run/postgresql /usr/lib/groonga/plugins; do
          if [ -e "$p" ]; then echo "present $p"; else echo "MISSING $p"; fi
        done
        echo "--- multigres tools"
        for c in pgctld pgbackrest; do command -v $c || true; done
        echo "--- modes and owners"
        for p in /etc/postgresql /etc/postgresql-custom /etc/pgctld-custom /docker-entrypoint-initdb.d; do
          [ -e "$p" ] && find "$p" -exec stat -c "%a %U:%G %n" {} +
        done | sort -k3
        for p in /usr/lib/postgresql /usr/lib/postgresql/bin /usr/share/postgresql /var/lib/postgresql \
          /var/lib/postgresql/data /run/postgresql /var/log/postgresql /home/postgres /tmp; do
          [ -e "$p" ] && stat -c "%a %U:%G %n" "$p"
        done
        echo "--- postgresql.conf (non-comment)"
        grep -v -E "^[[:space:]]*(#|$)" /etc/postgresql/postgresql.conf | sort
        echo "--- supautils.conf (non-comment)"
        grep -v -E "^[[:space:]]*(#|$)" /etc/postgresql-custom/supautils.conf | sort
        echo "--- initdb.d file list"
        cd /docker-entrypoint-initdb.d && find . -type f | sort
      ' > "$2" 2>&1 || { echo "probe command failed on $1" >&2; DIFFS=$((DIFFS + 1)); }
    }
    probe "$A" "$WORK/a.probe"
    probe "$B" "$WORK/b.probe"
    compare "runtime probe (pg version, users, extensions, key paths, modes, configs, initdb.d)" "$WORK/a.probe" "$WORK/b.probe"

    echo
    echo "image size (bytes): dockerfile $(docker image inspect -f '{{.Size}}' "$A"), nix $(docker image inspect -f '{{.Size}}' "$B")"
    if [[ $DIFFS -eq 0 ]]; then
      echo "No differences in compared aspects."
    else
      echo "$DIFFS aspect(s) differ (see above)."
      if $STRICT; then exit 1; fi
    fi
  '';
}
