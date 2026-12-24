{
  runCommand,
  closureInfo,
  jq,
}:
{ name, roots }:
runCommand "${name}-sbom.cdx.json" { nativeBuildInputs = [ jq ]; } ''
  jq -R -s --arg image "${name}" '
    def component:
      . as $path
      | ($path | ltrimstr("/nix/store/") | .[33:]) as $nv
      | ($nv | capture("^(?<name>.+?)-(?<version>[0-9].*)$")? // { name: $nv }) as $p
      | {
          type: "library",
          "bom-ref": $path,
          name: $p.name,
          properties: [{ name: "nix:store-path", value: $path }]
        }
        + (if $p.version then { version: $p.version } else {} end);
    {
      bomFormat: "CycloneDX",
      specVersion: "1.5",
      version: 1,
      metadata: { component: { type: "container", name: $image } },
      components: (split("\n") | map(select(length > 0)) | sort | map(component))
    }
  ' ${closureInfo { rootPaths = roots; }}/store-paths > $out
''
