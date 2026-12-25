#!/bin/sh
set -eu

# Docker images do not ship bsdtar. The AMI installs it in chroot-bootstrap-nix.sh.
INSTALLED=0
if ! command -v bsdtar >/dev/null 2>&1; then
	if command -v apt-get >/dev/null 2>&1; then
		DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null
		DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends libarchive-tools >/dev/null
	elif command -v apk >/dev/null 2>&1; then
		apk add --no-cache libarchive-tools >/dev/null
	fi
	INSTALLED=1
fi

cd /
MASKED="./etc/fstab ./boot/grub/grub.cfg ./etc/hostname ./etc/.updated ./etc/netplan/50-cloud-init.yaml ./etc/sudoers.d/90-cloud-init-users ./etc/supabase-release ./etc/shadow ./etc/shadow- ./home/ubuntu/.ssh/authorized_keys"
set --
for f in $MASKED; do set -- "$@" --exclude="$f"; done
# shellcheck disable=SC2016
MASK_SCRIPT='
# ext4 UUID (8-4-4-4-12 hex), or vfat volume ID (XXXX-XXXX): fstab, grub.cfg, the Packer key name
s/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}|[0-9A-F]{4}-[0-9A-F]{4}/UUID/g
# MAC address, six colon-separated hex pairs: netplan match
s/([0-9a-f]{2}:){5}[0-9a-f]{2}/MAC/g
# EC2 hostname ip-172-31-76-198, or a 12-hex Docker container ID on its own line
s/ip-[0-9]+-[0-9]+-[0-9]+-[0-9]+|^[0-9a-f]{12}$/HOST/
# systemd-update-done timestamp in /etc/.updated
s/TIMESTAMP_NSEC=[0-9]+/TIMESTAMP_NSEC=N/
# cloud-init creation date at the end of the sudoers header, "on Fri, 06 Nov 2026 12:11:44 +0000"
s/ on [A-Z][a-z]{2}, [0-9]{2} [A-Z][a-z]{2} [0-9]{4} [0-9:]{8} \+0000$/ on DATE/
# git sha suffix of the release version, 15.19.0.018-ge201765a45b8
s/-g[0-9a-f]{12}$/-gSHA/
# shadow password hash: second field starting with $, as in $6$salt$hash
s/^([^:]*:)\$[^:]*:/\1HASH:/
# shadow last-change day: third field, the build date in days since 1970
s/^([^:]*:[^:]*:)[0-9]+:/\1N:/
# ssh public key blob after the key type: authorized_keys
s/^(ssh-[a-z0-9]+) [A-Za-z0-9+\/=]+/\1 KEY/
'
mask() {
	sed -E -e "$MASK_SCRIPT"
}
{
	bsdtar --format=mtree \
		--options='!all,type,mode,uid,gid,sha256digest,link' \
		--exclude=./dev --exclude=./proc --exclude=./run --exclude=./sys --exclude=./tmp --exclude=./var/log --exclude=./data \
		--exclude='./etc/ssh/ssh_host_*' --exclude=./etc/machine-id --exclude=./nix/store/.links \
		--exclude='./boot/initrd.img-*' "$@" \
		-cf - . 2>/dev/null |
		sed -E '\#^\./nix/store/[0-9a-z]{32}-[^ /]+/#d'
	for f in ./boot/initrd.img-*; do
		[ -f "$f" ] || continue
		h=$(lsinitramfs "$f" | sort | sha256sum | cut -d' ' -f1)
		echo "$f type=file listing-hash sha256digest=$h"
	done
	for f in $MASKED; do
		[ -f "$f" ] || continue
		h=$(mask <"$f" | sha256sum | cut -d' ' -f1)
		echo "$f $(stat -c 'mode=%a uid=%u gid=%g' "$f") type=file masked sha256digest=$h"
	done
} | sort

if [ "$INSTALLED" = 1 ]; then
	if command -v apt-get >/dev/null 2>&1; then
		DEBIAN_FRONTEND=noninteractive apt-get remove -y --purge libarchive-tools >/dev/null
	elif command -v apk >/dev/null 2>&1; then
		apk del libarchive-tools >/dev/null
	fi
fi

echo '--- units ---'
systemctl list-unit-files --no-pager 2>/dev/null | sort
echo '--- users ---'
getent passwd | sort
echo '--- groups ---'
getent group | sort
echo '--- nft ---'
nft list ruleset 2>/dev/null || true
echo '--- sysctl ---'
sysctl -a 2>/dev/null | grep -Ev '^(fs\.(aio-nr|dentry-state|file-nr|inode-nr|inode-state)|kernel\.(ns_last_pid|pty\.nr|random\.(boot_id|entropy_avail|uuid))|net\.netfilter\.nf_conntrack_count) ' | sort
