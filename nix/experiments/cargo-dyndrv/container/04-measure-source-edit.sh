set -eu
export NIX_CONFIG="experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix
sandbox = false"
nix daemon >/tmp/daemon.log 2>&1 &
sleep 3
export NIX_REMOTE=unix:///nix/var/nix/daemon-socket/socket
D=$(nix build --print-out-paths --no-link path:/cdp#cargo-dyndrv)
rm -rf /work; cp -r /src /work && cd /work
B="nix build --no-link --print-out-paths"
PGCFGPKG=
PGDEV=
PGOUT=
PGLIB=
PGCFGPKG=$($B nixpkgs#postgresql_15.pg_config)
PGDEV=$($B 'nixpkgs#postgresql_15^dev')
PGOUT=$($B 'nixpkgs#postgresql_15^out')
PGLIB=$($B 'nixpkgs#postgresql_15^lib')
PGC="$PGCFGPKG $PGDEV $PGOUT $PGLIB"
PGCONFIG=$PGCFGPKG/bin/pg_config
test -x $PGCONFIG
CLANGW=$($B nixpkgs#llvmPackages.clang)
LIBCLANG=$($B 'nixpkgs#llvmPackages.libclang^lib')/lib
RUSTFMT=$($B nixpkgs#rustfmt)
echo "pg_config=$PGCONFIG libclang=$LIBCLANG"
nix shell nixpkgs#cargo nixpkgs#rustc nixpkgs#gcc nixpkgs#coreutils nixpkgs#gnused nixpkgs#jq -c sh -c '
  sed -i "s/crate-type = \[\"cdylib\", \"lib\"\]/crate-type = [\"cdylib\"]/" Cargo.toml
  CF="$(cat '"$CLANGW"'/nix-support/cc-cflags) $(cat '"$CLANGW"'/nix-support/libc-cflags)"
  INPUTS=$(nix path-info -r '"$CLANGW"' '"$LIBCLANG"' '"$RUSTFMT"' '"$PGC"' | jq -R . | jq -s .)
  jq -n --arg k "registry+https://github.com/rust-lang/crates.io-index#pgrx-pg-sys@0.12.6" \
    --arg pgc "'"$PGCONFIG"'" --arg lc "'"$LIBCLANG"'" --arg cf "$CF" --arg rf "'"$RUSTFMT"'/bin" \
    --argjson inputs "$INPUTS" \
    "{(\$k): {inputs: \$inputs, env: {PGRX_PG_CONFIG_PATH: \$pgc, LIBCLANG_PATH: \$lc, BINDGEN_EXTRA_CLANG_ARGS: \$cf, PGRX_PG_SYS_SKIP_BINDING_REWRITE: \"1\"}, path: [\$rf]}}" > extern.json
  cp extern.json /src-out/extern.json 2>/dev/null || true
  export CC=cc CXX=c++ PATH="'"$D"'/bin:$PATH"
  run() { # $1 = label
    drv=$('"$D"'/bin/cargo-dyndrv build --lib --no-default-features --features pg15 2>/work/dyndrv-$1.err) || { tail -20 /work/dyndrv-$1.err; exit 1; }
    nix build -L --keep-going --no-link --print-out-paths "$drv^*" > /work/build-$1.log 2>&1; rc=$?
    echo "[$1] rc=$rc rebuilt=$(grep -c "^building " /work/build-$1.log) drv=$drv"
    tail -1 /work/build-$1.log
  }
  run base
  out=$(tail -1 /work/build-base.log); ls -la $out | head; file_cmd=$(command -v file || true)
  echo "// touched" >> src/lib.rs
  run edit1
  echo "// touched again" >> src/lib.rs
  run edit2
  echo "units in graph: $(grep -c "^building " /work/build-base.log) built in base"
'
