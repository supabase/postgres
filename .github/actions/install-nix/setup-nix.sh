#!/usr/bin/env bash

# Version, installer checksum and shared nix.conf come from the checkout this
# action lives in (not the workspace root: some jobs check out into subdirectories).
installer_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/ansible/files/nix_installer
# shellcheck source=/dev/null
. "$installer_dir/version.env"
set -euo pipefail

if [[ ${SINGLE_USER:-false} != true ]] && { systemctl whoami &>/dev/null || [[ $(uname) == Darwin ]]; }; then
	# systemd is running so we can install in multi-user mode
	# or running on macos
	daemon=--daemon
	nixconfdir=/etc/nix
	path=/nix/var/nix/profiles/default/bin

	tmpdir=$(mktemp -d)
	trap 'cd; rm -rf $tmpdir' EXIT

	function maybesudo { sudo -H --preserve-env=GITHUB_TOKEN,AWS_REGION,AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY,AWS_SESSION_TOKEN,NIX_SIGN_SECRET_KEY env "$@"; }
else
	# Install in single-user mode: either systemd is *not* running, or the caller asked for it.
	# Useful for eval-heavy jobs which run faster without the daemon.
	daemon=--no-daemon
	nixconfdir=$HOME/.config/nix
	path=$HOME/.nix-profile/bin

	tmpdir=$nixconfdir

	function maybesudo { env "$@"; }
fi

maybesudo mkdir -p "$nixconfdir"
cp "$installer_dir/nix.conf" "$tmpdir/nix.conf"
cat >>"$tmpdir/nix.conf" <<-EOF
	always-allow-substitutes = true
	max-jobs = 5
EOF

if [[ -e /dev/kvm ]]; then
	sudo chown runner /dev/kvm
	sudo chmod 666 /dev/kvm
	echo 'extra-system-features = kvm' >>"$tmpdir/nix.conf"
elif [[ $(uname -s) == Linux ]]; then
	# No KVM here (for example Blacksmith arm runners).
	# Claim the feature anyway so VM tests can build.
	# QEMU then falls back to slow software emulation.
	echo 'extra-system-features = kvm' >>"$tmpdir/nix.conf"
fi

if [[ ${PUSH_TO_CACHE:?} == true ]]; then
	set -x
	maybesudo NIXCONFDIR="$nixconfdir" NIXBINDIR="$path" ./setup-push.sh >>"$tmpdir/nix.conf"
fi

maybesudo NIXCONFDIR="$nixconfdir" ./setup-github-access.sh >>"$tmpdir/nix.conf"

installer=$(mktemp)
curl -fsSL "https://releases.nixos.org/nix/nix-$NIX_VERSION/install" -o "$installer"
# macOS runners have shasum, not sha256sum
if command -v sha256sum >/dev/null; then sum=(sha256sum); else sum=(shasum -a 256); fi
echo "$NIX_INSTALLER_SHA256  $installer" | "${sum[@]}" -c -
sh "$installer" $daemon --yes --nix-extra-conf-file "$tmpdir/nix.conf"
rm -f "$installer"
cat "$nixconfdir/nix.conf"

# Add nix to PATH for subsequent steps
echo "$path" >>"${GITHUB_PATH:?}"
