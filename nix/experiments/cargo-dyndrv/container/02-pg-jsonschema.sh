set -eu
export NIX_CONFIG="experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix
sandbox = false"
nix daemon >/tmp/daemon.log 2>&1 &
sleep 3
export NIX_REMOTE=unix:///nix/var/nix/daemon-socket/socket
D=$(nix build --print-out-paths --no-link github:obsidiansystems/cargo-dyndrv#cargo-dyndrv 2>/dev/null)
rm -rf /work; cp -r /src /work && cd /work
nix shell nixpkgs#cargo nixpkgs#rustc nixpkgs#gcc nixpkgs#coreutils nixpkgs#gnused -c sh -c '
  sed -i "s/crate-type = \[\"cdylib\", \"lib\"\]/crate-type = [\"cdylib\"]/" Cargo.toml; grep -n crate-type Cargo.toml
  export CC=cc CXX=c++ PATH="'"$D"'/bin:$PATH"
  echo "== cargo-dyndrv build"; 
  drv=$('"$D"'/bin/cargo-dyndrv build --lib --no-default-features --features pg15 2>/work/dyndrv.err) || { tail -20 /work/dyndrv.err; exit 1; }
  echo "drv: $drv"; tail -5 /work/dyndrv.err
  echo "== nix build"
  nix build -L --keep-going --no-link "$drv^*" 2>&1 | tail -60
'
