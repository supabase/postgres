# Running the spike in Docker

macOS with Lix cannot run cargo-dyndrv (no dynamic derivations, no darwin
support). `nixos/nix:latest` is Nix 2.36.1 and has the features. The store lives
in the `dyndrv-nix` volume so reruns reuse builds.

```sh
docker volume create dyndrv-nix
S=nix/experiments/cargo-dyndrv/container
docker run --rm --platform linux/arm64 -v dyndrv-nix:/nix -v $PWD/$S:/run-scripts:ro \
  nixos/nix:latest sh /run-scripts/01-build-cargo-dyndrv.sh
git clone --depth 1 --branch v0.3.3 https://github.com/supabase/pg_jsonschema /tmp/pgj
docker run --rm --platform linux/arm64 -v dyndrv-nix:/nix -v $PWD/$S:/run-scripts:ro \
  -v /tmp/pgj:/src:ro nixos/nix:latest sh /run-scripts/02-pg-jsonschema.sh
```

`sandbox = false` is set for the spike. Do not copy that setting anywhere else.
