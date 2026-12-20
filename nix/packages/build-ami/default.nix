{
  lib,
  ansible,
  callPackage,
  coreutils,
  curl,
  dosfstools,
  dpkg,
  e2fsprogs,
  fetchurl,
  gawk,
  gnugrep,
  gptfdisk,
  jq,
  nix,
  runCommand,
  systemd,
  util-linux,
  yq-go,
  writeShellApplication,
  ...
}:

let
  root = ../../..;

  mmdebstrap = callPackage ./mmdebstrap.nix { };

  # The key mmdebstrap uses to check the Ubuntu packages.
  # nixpkgs does not have it, so we unpack it from the Ubuntu package that noble ships.
  # It is the trust root for everything mmdebstrap installs.
  # When you bump the version, also check the key fingerprints against the ones Ubuntu publishes.
  ubuntuKeyring =
    let
      deb = fetchurl {
        url = "https://archive.ubuntu.com/ubuntu/pool/main/u/ubuntu-keyring/ubuntu-keyring_2023.11.28.1_all.deb";
        hash = "sha256-Nt5DsVhTzK4AKOmnZ2E3cMcEgz+CWG8o6yYvAxGtuKg=";
      };
    in
    runCommand "ubuntu-archive-keyring.gpg" { nativeBuildInputs = [ dpkg ]; } ''
      dpkg-deb --fsys-tarfile ${deb} | tar -xO ./usr/share/keyrings/ubuntu-archive-keyring.gpg >$out
    '';

  amiSources = lib.fileset.toSource {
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
  name = "build-ami";

  runtimeInputs = [
    ansible
    coreutils
    curl
    dosfstools
    e2fsprogs
    gawk
    gnugrep
    gptfdisk
    jq
    mmdebstrap
    nix
    systemd
    util-linux
    yq-go
  ];

  text =
    lib.replaceStrings
      [ "@amiSources@" "@mmdebstrapHooks@" "@ubuntuKeyring@" ]
      [ (toString amiSources) "${mmdebstrap}/share/mmdebstrap/hooks" (toString ubuntuKeyring) ]
      (builtins.readFile ./build-ami.sh);

  meta = {
    description = "Build the disk images for an AMI locally with systemd-nspawn, in two stages";
    longDescription = ''
      Needs root, because it attaches loop devices and mounts filesystems, so it runs sudo itself.
      The build host must run the image's architecture unless IGNORE_WRONG_ARCH=iknowbest is set, and uses a pinned Ubuntu archive keyring for mmdebstrap.
      Stage 1 uses mmdebstrap to build a minimal Ubuntu into a root and a data disk image, and configures it with the Ansible playbook from the host.
      Stage 2 boots the same disk images in a container and runs the playbook's stage 2 tasks inside it.
      It writes the two disk images and a metadata.json to a new working/ami-* directory, which publish-ami uploads.
      It needs no AWS access.
    '';
  };
}
