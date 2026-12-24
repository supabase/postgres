{
  lib,
  cloud-utils,
  coreutils,
  curl,
  e2fsprogs,
  gawk,
  gitMinimal,
  gptfdisk,
  jq,
  qemu-utils,
  systemd,
  util-linux,
  writeShellApplication,
}:
let
  root = ../../..;
  qemuSources = lib.fileset.toSource {
    inherit root;
    fileset = lib.fileset.unions [
      (root + "/ansible")
      (root + "/audit-specs")
      (root + "/migrations/db")
      (root + "/packer")
    ];
  };
in
writeShellApplication {
  name = "build-qemu-image";

  runtimeInputs = [
    cloud-utils # growpart
    coreutils
    curl
    e2fsprogs
    gawk
    gitMinimal
    gptfdisk
    jq
    qemu-utils
    systemd
    util-linux
  ];

  text = lib.replaceStrings [ "@qemuSources@" ] [ (toString qemuSources) ] (
    builtins.readFile ./build-qemu-image.sh
  );
}
