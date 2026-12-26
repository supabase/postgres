{
  coreutils,
  curl,
  gitMinimal,
  gnugrep,
  gnused,
  lib,
  nix-update,
  oxfmt,
  writeShellApplication,
  writers,
}:
let
  # Adds the release Renovate bumped in an extension's .nix file to nix/ext/versions.json.
  add-ext-version = writers.writeNuBin "add-ext-version" {
    makeWrapperArgs = [
      "--prefix"
      "PATH"
      ":"
      (lib.makeBinPath [
        gitMinimal
        oxfmt
      ])
    ];
  } (builtins.readFile ./add-ext-version.nu);
in
writeShellApplication {
  name = "rehash";

  runtimeInputs = [
    add-ext-version
    coreutils
    curl
    gitMinimal
    gnugrep
    gnused
    nix-update
  ];

  text = builtins.readFile ./rehash.sh;
}
