{
  runCommand,
  shellcheck,
  dash,
}:
runCommand "manifest-snapshot"
  {
    nativeBuildInputs = [
      shellcheck
      dash
    ];
    script = ../../packer/scripts/manifest-snapshot.sh;
    meta.description = "POSIX sh rootfs snapshot, run inside the image it describes. Not runnable on the host.";
  }
  ''
    shellcheck --shell=sh "$script"
    dash -n "$script"
    install -Dm755 "$script" "$out/manifest-snapshot.sh"
  ''
