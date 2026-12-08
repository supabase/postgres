#!/usr/bin/env bash
# Write a manifest of a built qemu disk image to a file, in the same format as manifest-snapshot.sh.
# Usage: qemu-manifest.sh <disk image> <output file>
# Run it as root.
# It mounts the image read-only, so nothing in it changes.
set -euo pipefail

image=$1
output=$2
here=$(cd "$(dirname "$0")" && pwd)

# The raw copy goes next to the image, on the same disk, because /tmp can be a small RAM disk.
tmp=$(mktemp -d "$(dirname "$image")/manifest-XXXXXX")
loop=
made=()
cleanup() {
	umount --recursive "$tmp/root" 2>/dev/null || true
	[[ -n $loop ]] && losetup --detach "$loop"
	rm -f "${made[@]}"
	rm -rf "$tmp"
}
trap cleanup EXIT

# A qcow2 can't be mounted directly, so convert it to a raw file first.
# The file is sparse, so it takes little space.
qemu-img convert -O raw "$image" "$tmp/disk.raw"
# Attach it the way build-qemu-image does.
# The mounts below are read-only, so the manifest run changes nothing in the copy.
loop=$(losetup --find --show --partscan "$tmp/disk.raw")
# Wait for udev to create the partition devices, if the machine runs udev
if command -v udevadm >/dev/null; then
	udevadm settle
fi
# A container like the CI runner has no udev, so the kernel knows the partitions but /dev has no files for them.
# Make the missing ones from the numbers the kernel lists in /sys.
for sys in /sys/class/block/"$(basename "$loop")"p*; do
	node=/dev/$(basename "$sys")
	if [[ ! -e $node ]]; then
		IFS=: read -r major minor <"$sys/dev"
		mknod "$node" b "$major" "$minor"
		made+=("$node")
	fi
done

# Mount the root partition, then the partitions that the image's fstab mounts by label (boot and EFI), shallowest first.
mkdir "$tmp/root"
mount -o ro,noload "${loop}p1" "$tmp/root"
declare -A part_by_label=()
for part in "$loop"p*; do
	label=$(blkid --match-tag LABEL --output value "$part" || true)
	if [[ -n $label ]]; then
		part_by_label[$label]=$part
	fi
done
while read -r mountpoint label; do
	mount -o ro "${part_by_label[$label]}" "$tmp/root$mountpoint"
done < <(awk '$1 ~ /^LABEL=/ && $2 != "/" { sub(/^LABEL=/, "", $1); print length($2), $2, $1 }' "$tmp/root/etc/fstab" | sort -n | cut -d' ' -f2-)

sh "$here/manifest-snapshot.sh" "$tmp/root" >"$output"
