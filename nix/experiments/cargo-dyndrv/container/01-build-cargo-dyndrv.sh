set -eu
export NIX_CONFIG="experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix
sandbox = false
accept-flake-config = false"
nix --version
nix build --print-out-paths --no-link github:obsidiansystems/cargo-dyndrv#cargo-dyndrv -L 2>&1 | tail -40
