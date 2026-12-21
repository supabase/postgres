# shellcheck shell=bash

set -euxo pipefail

postgres_major_version=${1:-}
if [ -z "$postgres_major_version" ]; then
	echo "Usage: build-qemu-image <postgres-major-version> [arch]" >&2
	exit 1
fi

declare -A host2arch=([aarch64]=arm64 [x86_64]=amd64)
host=${host2arch[$(uname -m)]}
arch=${2:-$host}
# Set IGNORE_WRONG_ARCH=iknowbest to try anyway, for example on a host with qemu-user and binfmt set up
if [[ $arch != "$host" && ${IGNORE_WRONG_ARCH:-} != iknowbest ]]; then
	echo "Error: Can't build a '$arch' image on a '$host' host, the build runs the image's own binaries, set IGNORE_WRONG_ARCH=iknowbest to try anyway" >&2
	exit 1
fi

# These use the invoking directory, so they come before we switch to root.
git_sha=${GIT_SHA:-$(git rev-parse HEAD)}
# Callers pick up the output from working/ under the invoking directory.
# Making it before we switch to root means it belongs to the user.
output_parent=$PWD/working
mkdir -p "$output_parent"

# The build mounts filesystems and attaches loop devices
if [[ $EUID != 0 ]]; then
	exec sudo env "PATH=$PATH" "GIT_SHA=$git_sha" "BUILD_QEMU_IMAGE_OWNER=$(id -u):$(id -g)" "SUPA_TRIPWIRE_URL=${SUPA_TRIPWIRE_URL:-}" "IGNORE_WRONG_ARCH=${IGNORE_WRONG_ARCH:-}" "$0" "$@"
fi

system=$([[ $arch == arm64 ]] && echo aarch64-linux || echo x86_64-linux)
nix_store_paths=$(cat "$(nix build --no-link --print-out-paths "github:supabase/postgres/$git_sha#packages.$system.nix-store-paths-$postgres_major_version")")

workdir=$(mktemp -d "$output_parent/qemu-XXXXXX")
output_dir=$workdir/output-cloudimg
mkdir "$output_dir"

# Big temporary files live in the work directory, and the cleanup deletes them
scratch=$output_dir/scratch
mkdir "$scratch"

# The disks are the image we ship and a scratch /data disk, mirroring the AMI's separate data volume.
# The data disk is only used during the build, it isn't part of the artifact.
root_disk_size_gib=15
data_disk_size_gib=1

root_disk=
data_disk=
rootfs=$scratch/rootfs
# The work directory's random suffix makes the name unique, so a unit left by an earlier build can't block this one
nspawn_machine=supabase-qemu-image-${workdir##*-}

function cleanup {
	# A second Ctrl-C must not stop the cleanup half way
	trap '' INT TERM HUP
	set +e
	if machinectl status "$nspawn_machine" >/dev/null 2>&1; then
		systemctl stop "$nspawn_machine"
	fi
	umount --recursive "$rootfs" 2>/dev/null
	[[ -n $root_disk ]] && losetup --detach "$root_disk"
	[[ -n $data_disk ]] && losetup --detach "$data_disk"
	rm -rf "$scratch"
	# Hand the logs back to the invoking user even when the build failed
	if [[ -n ${BUILD_QEMU_IMAGE_OWNER:-} ]]; then
		chown -R "$BUILD_QEMU_IMAGE_OWNER" "$workdir"
	fi
}
# Turn Ctrl-C and a kill into a normal exit, so the EXIT trap always cleans up.
# Ignore SIGPIPE too: with `| tee`, Ctrl-C also kills tee, and the cleanup's own output would otherwise kill the script before it unmounts.
trap 'exit 130' INT
trap 'exit 143' TERM HUP
trap '' PIPE
trap cleanup EXIT

if [[ -z ${SUPA_TRIPWIRE_URL:-} ]]; then
	echo "::warning::SUPA_TRIPWIRE_URL is not set, building without supa-tripwire" >&2
fi

export LC_ALL=C.UTF-8
export TZ=UTC

# The build files are read relative to the sources
cd @qemuSources@
# shellcheck source=/dev/null
source packer/scripts/nspawn-common.sh

# Download the base image and check it against Ubuntu's checksums
cache=${XDG_CACHE_HOME:-$HOME/.cache}/build-qemu-image
mkdir -p "$cache"
base_url=https://cloud-images.ubuntu.com/minimal/releases/noble/release
base_image=ubuntu-24.04-minimal-cloudimg-$arch.img
curl --fail --silent --show-error --location --output "$cache/SHA256SUMS" "$base_url/SHA256SUMS"
function check_base_image {
	(cd "$cache" && grep " \*\?$base_image\$" SHA256SUMS | sha256sum --check -)
}
# Ubuntu replaces the image under the same name, so a cached copy can be out of date or cut short.
# Keep it only if it matches the checksums, otherwise download it again.
if [[ ! -f $cache/$base_image ]] || ! check_base_image; then
	rm -f "$cache/$base_image"
	curl --fail --silent --show-error --location --output "$cache/$base_image" "$base_url/$base_image"
	check_base_image
fi

# Make the root disk from it, with room to grow
qemu-img convert -O raw "$cache/$base_image" "$scratch/root.img"
truncate --size="${root_disk_size_gib}G" "$scratch/root.img"
# Change the partition table in the image file before it is attached.
# On a loop device, udev re-reads the table after the tool closes it, and the partitions briefly disappear.
sgdisk --move-second-header "$scratch/root.img"
# Partition 1 is the root filesystem and the last one on the disk
growpart "$scratch/root.img" 1
# --partscan makes the kernel read the partition table while attaching, so the partition devices exist when losetup returns
root_disk=$(losetup --find --show --partscan "$scratch/root.img")
sync_partitions "$root_disk"
print_loop_sectors "$root_disk"
root_part=${root_disk}p1
e2fsck -f -p "$root_part"
resize2fs "$root_part"

# Mount the root, then everything the image's fstab mounts by label (the boot and EFI partitions), shallowest first
mkdir -p "$rootfs"
mount -o noatime "$root_part" "$rootfs"
declare -A part_by_label=()
for part in "$root_disk"p*; do
	label=$(blkid --match-tag LABEL --output value "$part" || true)
	if [[ -n $label ]]; then
		part_by_label[$label]=$part
	fi
done
while read -r mountpoint label; do
	mount "${part_by_label[$label]}" "$rootfs$mountpoint"
done < <(awk '$1 ~ /^LABEL=/ && $2 != "/" { sub(/^LABEL=/, "", $1); print length($2), $2, $1 }' "$rootfs/etc/fstab" | sort -n | cut -d' ' -f2-)

# Format and mount the data disk like the surrogate does for the AMI
truncate --size="${data_disk_size_gib}G" "$scratch/data.img"
data_disk=$(losetup --find --show "$scratch/data.img")
mkfs.ext4 "$data_disk"
# Same reservation as surrogate-bootstrap-nix.sh
tune2fs -r $((100 * 1024 * 1024 / 4096)) "$data_disk"
mkdir -p "$rootfs/data"
mount -o defaults,discard "$data_disk" "$rootfs/data"

# There is no cloud-init datasource to wait for in a container, so keep it from running
touch "$rootfs/etc/cloud/cloud-init.disabled"

# The container needs the loop devices for grub-probe, which update-grub runs.
# update-grub writes root=UUID=... only when /dev/disk/by-uuid has a link for the root filesystem.
# Without the host's links it writes the loop device instead, and the image can't find its root when it boots.
binds=(--bind-ro=/run/udev --bind-ro=/dev/disk --bind="$root_disk" --bind="$data_disk")
for dev in "$root_disk"p[0-9]*; do
	binds+=(--bind="$dev")
done
boot_container "$nspawn_machine" "$scratch/bin" "$rootfs" "${binds[@]}"

# The container cleans /tmp as it boots, so copy the build files in afterwards
mkdir -p "$rootfs/tmp/ansible-playbook"
cp -r ansible audit-specs "$rootfs/tmp/ansible-playbook/"
cp -r migrations "$rootfs/tmp/"
cp packer/scripts/cleanup-qemu.sh packer/scripts/provision-common.sh "$rootfs/tmp/"
cp packer/scripts/qemu-bootstrap-nix.sh "$rootfs/tmp/"

# Nothing in the bootstrap reads stdin.
# Without this it inherits our terminal, and a terminal stop signal can leave nsenter stopped after the bootstrap has finished.
nspawn-exec /dummy-does-not-exist env \
	"NIX_STORE_PATHS=$(jq -cn --argjson paths "$nix_store_paths" '{nix_store_paths: $paths}')" \
	"POSTGRES_MAJOR_VERSION=$postgres_major_version" \
	bash -c 'cd /tmp/ansible-playbook && exec /tmp/qemu-bootstrap-nix.sh' \
	</dev/null

stop_container "$nspawn_machine"
rm -f "$rootfs/etc/cloud/cloud-init.disabled" "$rootfs/tmp/qemu-bootstrap-nix.sh"

# Free blocks go back to the sparse file, so they don't take space in the image
fstrim "$rootfs"
umount --recursive "$rootfs"
losetup --detach "$root_disk"
root_disk=
losetup --detach "$data_disk"
data_disk=

# Same output name as before so the callers don't change
qemu-img convert -c -O qcow2 -o compression_type=zstd "$scratch/root.img" "$output_dir/packer-cloudimg"
