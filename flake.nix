{
  description = "Tools for deploying PostgreSQL and extensions";

  # Skip rebuilding all the packages, download instead.
  # See nix/docs/binary-cache.nix to set it up.

  inputs = {
    devshell.url = "github:numtide/devshell";
    devshell.inputs.nixpkgs.follows = "nixpkgs";
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-utils.url = "github:numtide/flake-utils";
    git-hooks.inputs.nixpkgs.follows = "nixpkgs";
    git-hooks.url = "github:cachix/git-hooks.nix";
    # FIXME: remove custom fork when this PR is merged:
    # https://github.com/supabase/auth/pull/2166
    gotrue.inputs.nixpkgs.follows = "nixpkgs";
    gotrue.url = "github:yvan-sraka/auth";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    nix-darwin.url = "github:nix-darwin/nix-darwin";
    nix-editor.inputs.nixpkgs.follows = "nixpkgs";
    nix-editor.inputs.utils.follows = "flake-utils";
    nix-editor.url = "github:snowfallorg/nix-editor";
    nix-eval-jobs.inputs.flake-parts.follows = "flake-parts";
    nix-eval-jobs.inputs.treefmt-nix.follows = "treefmt-nix";
    nix-eval-jobs.url = "github:nix-community/nix-eval-jobs";
    nix2container.inputs.nixpkgs.follows = "nixpkgs";
    nix2container.url = "github:nlewo/nix2container";
    # Pin to a specific nixpkgs version that has compatible v8 and curl versions
    # for extensions that require older package versions
    nixpkgs-oldstable.url = "github:NixOS/nixpkgs/a76c4553d7e741e17f289224eda135423de0491d";
    nixpkgs-oldstable.flake = false;
    # Older clang and glibc for building extensions on old pgrx versions (before 0.11.3)
    nixpkgs-2211.url = "https://channels.nixos.org/nixos-22.11/nixexprs.tar.xz";
    nixpkgs-2211.flake = false;
    # Reference for the collation checks. Never bump it.
    # Databases created since 15.14.1.072 / 17.6.1.072 record glibc 2.40
    # and ICU 75.1 as their collation versions. A library that sorts
    # differently leaves their indexes mis-ordered.
    nixpkgs-glibc-reference.url = "https://releases.nixos.org/nixos/unstable/nixos-26.05pre921484.fb7944c166a3/nixexprs.tar.xz";
    nixpkgs-glibc-reference.flake = false;
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";
    rust-overlay.inputs.nixpkgs.follows = "nixpkgs";
    rust-overlay.url = "github:oxalica/rust-overlay";
    system-manager.inputs.nixpkgs.follows = "nixpkgs";
    # FIXME: remove custom branch when this PR is merged:
    # https://github.com/numtide/system-manager/pull/266
    system-manager.url = "github:numtide/system-manager/users";
    treefmt-nix.inputs.nixpkgs.follows = "nixpkgs";
    treefmt-nix.url = "github:numtide/treefmt-nix";
  };

  outputs =
    { flake-utils, ... }@inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } (_: {
      systems = with flake-utils.lib; [
        system.x86_64-linux
        system.aarch64-linux
        system.aarch64-darwin
      ];

      imports = [
        nix/apps.nix
        nix/checks.nix
        nix/config.nix
        nix/devShells.nix
        nix/fmt.nix
        nix/hooks.nix
        nix/hosts.nix
        nix/nixpkgs.nix
        nix/packages
        nix/systemModules
        nix/systemConfigs.nix
        nix/tools
      ];
    });
}
