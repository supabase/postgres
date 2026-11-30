#!/usr/bin/env bash

readonly version=2.35.3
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
cat >"$tmpdir/nix.conf" <<-EOF
	always-allow-substitutes = true
	extra-experimental-features = flakes nix-command
	extra-substituters = https://nix-postgres-artifacts.s3.amazonaws.com
	extra-trusted-public-keys = nix-postgres-artifacts:dGZlQOvKcNEjvT7QEAJbcV6b6uk7VF/hWMjhYleiaLI=
	max-jobs = 5
EOF

if [[ $(uname -s) == Linux ]] && mountpoint --quiet /nix; then
	# /nix is a sticky disk, which is network storage. Build on local disk.
	echo 'build-dir = /var/lib/nix-builds' >>"$tmpdir/nix.conf"
fi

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

if [[ $(uname -s) == Linux && $("$path/nix" --version 2>/dev/null) == "nix (Nix) $version" ]]; then
	# A sticky disk mounted at /nix already holds this Nix version.
	# Do what the installer does outside /nix, with its user and group IDs.
	sudo groupadd --system --gid 30000 nixbld
	for i in {1..32}; do
		sudo useradd --system --no-user-group --gid nixbld --groups nixbld --uid $((30000 + i)) \
			--home-dir /var/empty --shell /sbin/nologin "nixbld$i"
	done
	{
		cat "$tmpdir/nix.conf"
		echo 'build-users-group = nixbld'
	} | sudo tee "$nixconfdir/nix.conf" >/dev/null
	sudo systemctl link /nix/var/nix/profiles/default/lib/systemd/system/nix-daemon.service
	sudo systemctl enable /nix/var/nix/profiles/default/lib/systemd/system/nix-daemon.socket
	sudo systemctl start nix-daemon.socket
else
	curl -L https://releases.nixos.org/nix/nix-$version/install | sh -s -- $daemon --yes --nix-extra-conf-file "$tmpdir/nix.conf"
fi
cat "$nixconfdir/nix.conf"

# Add nix to PATH for subsequent steps
echo "$path" >>"${GITHUB_PATH:?}"
