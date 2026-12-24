# Update Nix Dependencies

This document explains how to update various dependencies used in the nix configuration.

## Updating Packer

Packer is used for creating machine images. The flake uses nixpkgs' `pkgs.packer` everywhere
(`packages.packer`, the dev shell and treefmt), so it moves with the `nixpkgs` input.
`nix/nixpkgs.nix` carries a temporary override that patches its go-m1cpu dependency.

### Steps to update Packer version:

1. Run `nix flake update nixpkgs`.
2. If the override assertion in `nix/nixpkgs.nix` trips, remove the packer override and `nix/patches/packer-go-m1cpu-0.2.2.patch`.
3. Run `nix build .#packer`, then `nix flake check -L`.

### Notes:

- Always check the [Packer changelog](https://github.com/hashicorp/packer/releases) for breaking changes
- Packer uses Go, so ensure compatibility with the Go version specified in the flake inputs
- The current Go version is specified in `flake.nix` under `nixpkgs-go124` input
- If updating to a major version, test all packer templates (`.pkr.hcl` files) in the repository

## Updating Other Dependencies

Similar patterns can be followed for other dependencies defined in the nix packages. Always:

1. Check for breaking changes in changelogs
2. Update version numbers and hashes
3. Run local tests
4. Verify functionality before creating PR
