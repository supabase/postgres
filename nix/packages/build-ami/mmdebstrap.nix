{
  lib,
  pkgs,
  stdenv,
  fetchurl,
  linuxHeaders,
  makeWrapper,
  perl,
  apt,
  coreutils,
  dpkg,
  findutils,
  gnugrep,
  gnupg,
  gnused,
  gnutar,
  gzip,
  util-linux,
  xz,
  zstd,
}:

# nixpkgs does not have mmdebstrap, so we package the upstream script ourselves.
# It is one Perl script that drives apt and dpkg, plus some shell hooks.
# Once nixpkgs has it, the build fails here so we remember to switch to it and delete this file.
assert lib.assertMsg (!(pkgs ? mmdebstrap))
  "nixpkgs now has mmdebstrap: use pkgs.mmdebstrap and delete nix/packages/build-ami/mmdebstrap.nix";
stdenv.mkDerivation (finalAttrs: {
  pname = "mmdebstrap";
  version = "1.7.0";

  src = fetchurl {
    url = "https://deb.debian.org/debian/pool/main/m/mmdebstrap/mmdebstrap_${finalAttrs.version}.orig.tar.gz";
    hash = "sha256-r00Q2H9x1blK1ScqACIxFQx4F+Ifo97an2d3X0MAUyc=";
  };

  nativeBuildInputs = [
    makeWrapper
    perl
  ];
  buildInputs = [
    linuxHeaders
    perl
  ];

  # nixpkgs' apt keeps its config and state under its own store path, as paths relative to apt's Dir setting.
  # mmdebstrap sets Dir to the new root, so apt would look for <root>/nix/store/... and fail.
  # Set the same relative paths Debian's apt uses, so they land in the new root.
  # apt also picks its packaging system by looking for dpkg's status file, which a host like NixOS doesn't have.
  # So name the system outright.
  postPatch = ''
    substituteInPlace mmdebstrap --replace-fail \
      'print $conf "Dir \"$options->{root}\";\n";' \
      'print $conf "Dir \"$options->{root}\";\nDir::Etc \"etc/apt\";\nDir::State \"var/lib/apt\";\nDir::Cache \"var/cache/apt\";\nDir::Log \"var/log/apt\";\nAPT::System \"Debian dpkg interface\";\n";'
  '';

  # mmdebstrap loads syscall.ph and sys/ioctl.ph to get the syscall numbers for this architecture.
  # Debian's perl ships these files, but nixpkgs' perl does not, so we make them from the C headers.
  # h2ph complains about the 32-bit glibc headers that are missing here, so we check the result ourselves.
  buildPhase = ''
    runHook preBuild
    ph=$PWD/ph
    mkdir -p "$ph"
    (cd ${lib.getDev stdenv.cc.libc}/include && h2ph -d "$ph" -a syscall.h sys/ioctl.h >/dev/null 2>&1) || true
    PERL5LIB=$ph perl -e 'require "syscall.ph"; require "sys/ioctl.ph"; &SYS_unshare; &SYS_mount; &TIOCSCTTY'
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 mmdebstrap $out/bin/mmdebstrap
    mkdir -p $out/lib/perl5
    cp -r ph/. $out/lib/perl5/
    mkdir -p $out/share/mmdebstrap
    cp -r hooks $out/share/mmdebstrap/
    echo 'APT::System "Debian dpkg interface";' >$out/share/mmdebstrap/host-apt.conf
    substituteInPlace $out/bin/mmdebstrap --replace-quiet /usr/share/mmdebstrap $out/share/mmdebstrap
    runHook postInstall
  '';

  # The host's own tools, like newuidmap for --mode=unshare, stay on the PATH after these.
  # mmdebstrap runs apt on the host before it writes its own apt config, to read apt's defaults.
  # On a host without dpkg's status file, like NixOS, apt then fails with "Unable to determine a suitable packaging system type".
  # host-apt.conf names the packaging system for those first calls.
  # --set-default keeps an APT_CONFIG that the caller already set.
  postFixup = ''
    wrapProgram $out/bin/mmdebstrap --prefix PERL5LIB : $out/lib/perl5 \
      --set-default APT_CONFIG $out/share/mmdebstrap/host-apt.conf \
      --prefix PATH : ${
        lib.makeBinPath [
          apt
          coreutils
          dpkg
          findutils
          gnugrep
          gnupg
          gnused
          gnutar
          gzip
          perl
          util-linux
          xz
          zstd
        ]
      }
  '';

  meta = {
    description = "Create a Debian or Ubuntu chroot with apt, like debootstrap but faster";
    homepage = "https://gitlab.mister-muffin.de/josch/mmdebstrap";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "mmdebstrap";
  };
})
