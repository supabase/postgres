{
  writeShellApplication,
  diffutils,
  gnused,
  coreutils,
}:
writeShellApplication {
  name = "manifest-diff";
  runtimeInputs = [
    diffutils
    gnused
    coreutils
  ];
  text = ''
    if (( $# != 4 )); then
      echo "Usage: manifest-diff <manifest_old> <manifest_new> <publish_hint> <diff_path>" >&2
      exit 1
    fi
    MANIFEST_PATH="$1"
    CURRENT_MANIFEST_PATH="$2"
    PUBLISH_HINT="$3"
    DIFF_PATH="$4"

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT

    if [[ -s "$MANIFEST_PATH" ]]; then
      BASELINE_VERSION=$(sed -n 's/^# version: //p' "$MANIFEST_PATH" | head -1)
      tail -n +2 "$MANIFEST_PATH" > "$work/baseline.txt"
    else
      touch "$work/baseline.txt"
      BASELINE_VERSION=""
    fi
    mv "$CURRENT_MANIFEST_PATH" "$MANIFEST_PATH"
    {
      if [[ -z "$BASELINE_VERSION" ]]; then
        echo "No baseline cached yet. $PUBLISH_HINT"
      elif diff -q "$work/baseline.txt" "$MANIFEST_PATH" > /dev/null; then
        echo "No changes vs baseline $BASELINE_VERSION."
      else
        echo "baseline: $BASELINE_VERSION"
        diff \
          --old-line-format='-%L' \
          --new-line-format='+%L' \
          --unchanged-group-format=$'... %dn unchanged\n' \
          "$work/baseline.txt" "$MANIFEST_PATH" |
          awk '
            /^-\.\/nix\/store\// { removed++; next }
            /^\+\.\/nix\/store\// { added++; next }
            { print }
            END { if (added || removed) printf "nix store: +%d -%d paths\n", added, removed }
          ' || true
      fi
    } | tee "$DIFF_PATH"
  '';
}
