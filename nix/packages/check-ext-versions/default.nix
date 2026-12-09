{
  gh,
  nix,
  writeNushellApplication,
}:
writeNushellApplication {
  name = "check-ext-versions";
  runtimeInputs = [
    gh
    nix
  ];
  text = builtins.readFile ./check-ext-versions.nu;
}
