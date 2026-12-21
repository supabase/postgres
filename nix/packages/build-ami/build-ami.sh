# shellcheck shell=bash

set -euxo pipefail

die() {
	echo "error: $*" >&2
	exit 1
}

original_args=("$@")
declare arch='' git_sha='' packages_git_sha='' postgres_major_version=''
while (($#)); do
	value=${2:-}
	case $1 in
	--arch) arch=$value ;;
	--git-sha) git_sha=$value ;;
	--packages-git-sha) packages_git_sha=$value ;;
	--postgres-major-version) postgres_major_version=$value ;;
	*) die "unknown option '$1'" ;;
	esac
	[[ -n $value && $value != --* ]] || die "missing value for $1"
	shift 2
done

required_arg() {
	local name=$1 value=$2
	[[ -n $value ]] || die "--$name is required"
}

required_arg git-sha "$git_sha"
required_arg arch "$arch"
case $arch in
amd64) aws_arch=x86_64 system=x86_64-linux ;;
arm64) aws_arch=arm64 system=aarch64-linux ;;
*) die "invalid arch '$arch', must be 'amd64' or 'arm64'" ;;
esac

required_arg postgres-major-version "$postgres_major_version"
case $postgres_major_version in
15 | 17 | orioledb-17) ;;
*) die "invalid PostgreSQL major version '$postgres_major_version', must be '15'; '17'; or 'orioledb-17'" ;;
esac

# The build runs the image's own binaries, so it can only build for the architecture it runs on.
# Set IGNORE_WRONG_ARCH=iknowbest to try anyway, for example on a host with qemu-user and binfmt set up.
declare -A host2arch=([aarch64]=arm64 [x86_64]=amd64)
host=${host2arch[$(uname -m)]}
if [[ $arch != "$host" && ${IGNORE_WRONG_ARCH:-} != iknowbest ]]; then
	die "can't build a '$arch' image on a '$host' host, the build runs the image's own binaries, set IGNORE_WRONG_ARCH=iknowbest to try anyway"
fi

if [[ ${CI:-false} == true ]]; then
	[[ -n ${GITHUB_RUN_ID:-} ]] || die "GITHUB_RUN_ID is required when CI=true"
	execution_id=$postgres_major_version-$arch-$GITHUB_RUN_ID
else
	execution_id=$postgres_major_version-$arch-$git_sha
fi

# Callers pick up the output from working/ under the invoking directory.
# Making it before we switch to root means it belongs to the user.
output_parent=$PWD/working
mkdir -p "$output_parent"

# The build mounts filesystems and attaches loop devices.
if [[ $EUID != 0 ]]; then
	# Tracing would print the supa-tripwire URL into the log
	{ set +x; } 2>/dev/null
	forward=("PATH=$PATH" "BUILD_AMI_OWNER=$(id -u):$(id -g)")
	# Not compgen, because the bash that writeShellApplication uses is built without it
	for name in "${!GITHUB_@}" "${!RUNNER_@}" CI AMI_RELEASE SUPA_TRIPWIRE_URL IGNORE_WRONG_ARCH; do
		if [[ -v $name ]]; then
			forward+=("$name=${!name}")
		fi
	done
	exec sudo env "${forward[@]}" "$0" "${original_args[@]}"
fi

packages_git_sha=${packages_git_sha:-$git_sha}

# must run before the cd otherwise we get an error like `error: installable '/nix/store/...-amiSources' does not correspond to a Nix language value`
nix_store_paths=$(cat "$(nix build --no-link --print-out-paths "github:supabase/postgres/$packages_git_sha#packages.$system.nix-store-paths-$postgres_major_version")")

cd @amiSources@

postgres_release_version=$(yq -er ".postgres_release.postgres$postgres_major_version" ansible/postgres_release.yml) || die "unknown PostgreSQL major version '$postgres_major_version'"

ami_name=supabase-postgres-$aws_arch
if [[ ${AMI_RELEASE:-false} != true ]]; then
	postgres_release_version+=-g${git_sha:0:12}
fi
ami_name+=-$postgres_release_version

write_output() {
	if [[ -n ${GITHUB_OUTPUT:-} ]]; then
		printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
	fi
}

if [[ -z ${SUPA_TRIPWIRE_URL:-} ]]; then
	echo "::warning::SUPA_TRIPWIRE_URL is not set, building without supa-tripwire" >&2
fi

export LC_ALL=C.UTF-8
export TZ=UTC
export POSTGRES_MAJOR_VERSION=$postgres_major_version

# shellcheck source=/dev/null
source packer/scripts/provision-common.sh
# shellcheck source=/dev/null
source packer/scripts/nspawn-common.sh

workdir=$(mktemp -d "$output_parent/ami-XXXXXX")
# Big temporary files and the mounted root filesystem live here, and the cleanup deletes them
scratch=$workdir/scratch
mkdir "$scratch"
rootfs=$scratch/rootfs

# These two sizes are what the AMI ships.
# The data disk is mounted at /data (PostgreSQL data and WAL), and consumers can override its size at launch.
root_disk_size_gib=10
data_disk_size_gib=1
root_disk=
data_disk=
# The work directory's random suffix makes the name unique, so a unit left by an earlier build can't block this one
nspawn_machine=supabase-ami-image-${workdir##*-}

function cleanup {
	# A second Ctrl-C must not stop the cleanup half way
	trap '' INT TERM HUP
	set +e
	# If stage 2 failed, keep its Ansible log.
	# It is in the container's /tmp, which goes away when we unmount it.
	if [[ -f $rootfs/tmp/ansible.log && ! -f $workdir/ansible-stage2.log ]]; then
		cp "$rootfs/tmp/ansible.log" "$workdir/ansible-stage2.log"
	fi
	if machinectl status "$nspawn_machine" >/dev/null 2>&1; then
		systemctl stop "$nspawn_machine"
	fi
	umount --recursive "$rootfs" 2>/dev/null
	[[ -n $root_disk ]] && losetup --detach "$root_disk"
	[[ -n $data_disk ]] && losetup --detach "$data_disk"
	rm -rf "$scratch"
	# Hand the images and logs back to the invoking user even when the build failed
	if [[ -n ${BUILD_AMI_OWNER:-} ]]; then
		chown -R "$BUILD_AMI_OWNER" "$workdir"
	fi
}
# Turn Ctrl-C and a kill into a normal exit, so the EXIT trap always cleans up.
# Ignore SIGPIPE too: with `| tee`, Ctrl-C also kills tee, and the cleanup's own output would otherwise kill the script before it unmounts.
trap 'exit 130' INT
trap 'exit 143' TERM HUP
trap '' PIPE
trap cleanup EXIT

#################
# Disks         #
#################

function create_disk_images {
	truncate --size="${root_disk_size_gib}G" "$workdir/root.img"
	truncate --size="${data_disk_size_gib}G" "$workdir/data.img"
}

# Partition 1 is the bootloader (the GRUB partition on amd64, the EFI system partition on arm64) and partition 2 is the root filesystem.
# We write the partition table to the image file before it is attached.
# On a loop device, udev re-reads the table after the tool closes it, and the partitions briefly disappear.
function create_partition_table {
	local image=$workdir/root.img
	local sgdisk=(sgdisk -Zg)
	if [[ $arch == arm64 ]]; then
		sgdisk+=(-n1:0:+100MiB -t1:EF00 -c1:UEFI)
	else
		sgdisk+=(-n1:0:+1MiB -t1:EF02 -c1:GRUB)
	fi
	sgdisk+=(-n2:0:0 -t2:8300 -c2:ROOT)
	"${sgdisk[@]}" "$image"
}

# --partscan makes the kernel read the partition table while attaching, so the partition devices (loop0p1, ...) exist when losetup returns
function attach_disks {
	root_disk=$(losetup --find --show --partscan "$workdir/root.img")
	data_disk=$(losetup --find --show "$workdir/data.img")
	sync_partitions "$root_disk"
	print_loop_sectors "$root_disk"
}

function detach_disks {
	losetup --detach "$root_disk" "$data_disk"
	root_disk=
	data_disk=
}

function format_disks {
	mkfs.ext4 -m0.1 "${root_disk}p2"
	if [[ $arch == arm64 ]]; then
		mkfs.fat -F32 "${root_disk}p1"
	fi

	mkfs.ext4 "$data_disk"

	# Explicitly reserving 100MiB worth of blocks for the data volume
	#
	# Any changes here should be propagated to ansible/files/admin_api_scripts/grow_fs.sh
	tune2fs -r $((100 * 1024 * 1024 / 4096)) "$data_disk"
}

function mount_disks {
	mount_root_partition
	mount_other_disks
}

function mount_root_partition {
	mkdir -p "$rootfs"
	mount -o noatime,nodiratime "${root_disk}p2" "$rootfs"
}

function mount_other_disks {
	if [[ $arch == arm64 ]]; then
		mkdir -p "$rootfs/boot/efi"
		mount "${root_disk}p1" "$rootfs/boot/efi"
	fi
	mkdir -p "$rootfs/data"
	mount -o defaults,discard "$data_disk" "$rootfs/data"
}

# Keep build scratch files off the root volume so they don't end up in the AMI
function mount_tmp {
	mkdir -p "$rootfs/tmp"
	mount -t tmpfs -o mode=1777 tmpfs "$rootfs/tmp"
}

function umount_disks {
	umount --recursive "$rootfs"
}

# The container needs the loop devices for grub-install and blkid.
# update-grub writes root=UUID=... only when /dev/disk/by-uuid has a link for the root filesystem.
# Without the host's links it writes the loop device instead, and the image can't find its root when it boots.
function boot_target {
	local binds=(--bind-ro=/run/udev --bind-ro=/dev/disk --bind="$root_disk" --bind="$data_disk") dev
	for dev in "$root_disk"p[0-9]*; do
		binds+=(--bind="$dev")
	done
	boot_container "$nspawn_machine" "$scratch/bin" "$rootfs" "${binds[@]}"
}

#################
# Stage 1       #
#################

function bootstrap_rootfs {
	local archive security_mirror source host_sources keyring=@ubuntuKeyring@
	if [[ $arch == arm64 ]]; then
		archive=http://ports.ubuntu.com/ubuntu-ports
		security_mirror=$archive
	else
		archive=http://archive.ubuntu.com/ubuntu
		security_mirror=http://security.ubuntu.com/ubuntu
	fi

	# Download from the Ubuntu mirrors that the host's apt already uses, when the host runs noble.
	# CI runners point apt at mirrors near them, sometimes with a mirror list file, and mmdebstrap's apt reads that the same way.
	# Other repos like Microsoft's also publish "noble main", so we only take sources whose Release file says they come from Ubuntu.
	# apt only knows that after apt-get update, so a host that never ran it uses the defaults below.
	host_sources=()
	if command -v apt-get >/dev/null; then
		# shellcheck disable=SC2016 # $(REPO_URI) is apt's format syntax, not the shell's
		mapfile -t host_sources < <(apt-get indextargets --format '$(REPO_URI)' \
			'Origin: Ubuntu' 'Release: noble' 'Component: main' 'Created-By: Packages' "Architecture: $arch")
	fi
	if ((${#host_sources[@]})); then
		source=${host_sources[0]%/}
	elif [[ $arch == arm64 ]]; then
		# Ubuntu has no mirror list for arm64, so use the main archive
		source=$archive
	else
		# Ubuntu's official mirrors near this machine, picked by its IP address.
		# Then kernel.org's mirror, and the main archive last in case they all fail.
		# apt tries them in order, and moves on to the next one when a download fails.
		curl --fail --silent --show-error --location --retry 3 http://mirrors.ubuntu.com/mirrors.txt >"$scratch/mirrors.txt"
		printf '%s\n' http://mirrors.edge.kernel.org/ubuntu "$archive" >>"$scratch/mirrors.txt"
		source=mirror+file:$scratch/mirrors.txt
	fi

	# The container boots the new root, so it needs systemd from the start.
	# minbase leaves out the packages systemd recommends, so chroot-bootstrap-nix.sh installs the ones the image needs.
	# A stuck download fails after 30 seconds and apt retries it, instead of waiting for the default timeout.
	# mmdebstrap mounts /proc, /sys and /dev in the new root and changes how / is mounted, so give it its own mount namespace.
	unshare --mount mmdebstrap --arch="$arch" --variant=minbase --keyring="$keyring" \
		--include=systemd-sysv,ubuntu-keyring \
		--aptopt='Acquire::Retries "5"' --aptopt='Acquire::http::Timeout "30"' \
		noble "$rootfs" "deb $source noble main"

	# mmdebstrap saves the --aptopt settings in the new root, but they are only for the build
	rm "$rootfs/etc/apt/apt.conf.d/99mmdebstrap"
	# Two files debootstrap writes and mmdebstrap doesn't, so the image stays the same.
	# The fstab placeholder, which the playbook replaces with the real filesystems.
	echo "# UNCONFIGURED FSTAB FOR BASE SYSTEM" >"$rootfs/etc/fstab"
	# The timezone link, which works once the playbook installs tzdata.
	ln -s /usr/share/zoneinfo/UTC "$rootfs/etc/localtime"

	# Same layout as the Ubuntu cloud images: one deb822 file, and the security updates come from their own archive
	echo "# Ubuntu sources have moved to /etc/apt/sources.list.d/ubuntu.sources" >"$rootfs/etc/apt/sources.list"
	mkdir -p "$rootfs/etc/apt/sources.list.d"
	cat >"$rootfs/etc/apt/sources.list.d/ubuntu.sources" <<-EOF
		Types: deb
		URIs: $archive
		Suites: noble noble-updates noble-backports
		Components: main restricted universe multiverse
		Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

		Types: deb
		URIs: $security_mirror
		Suites: noble-security
		Components: main restricted universe multiverse
		Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
	EOF
}

# The image ships a 1 GiB swap file, which its fstab turns on at boot.
# We make it here, with the disks, because mkswap inside the container reads the host's /proc/swaps.
# It refuses when the host also has a /swapfile, as the CI runners do.
# The playbook's swapfile task skips making the file because it already exists, and still adds it to fstab.
function create_swapfile {
	fallocate -l 1G "$rootfs/swapfile"
	chmod 600 "$rootfs/swapfile"
	mkswap "$rootfs/swapfile"
}

function setup_target_environment {
	boot_target

	# The container cleans /tmp as it boots, so copy the build files in afterwards
	cp -r migrations "$rootfs/tmp/"

	# Copy the bootstrap script into place and execute inside the container
	cp packer/scripts/provision-common.sh "$rootfs/tmp/provision-common.sh"
	cp packer/scripts/chroot-bootstrap-nix.sh "$rootfs/tmp/chroot-bootstrap-nix.sh"
	# Nothing in the bootstrap reads stdin.
	# Without this it inherits our terminal, and a terminal stop signal can leave nsenter stopped after the bootstrap has finished.
	nspawn-exec /dummy-does-not-exist env ROOT_DISK="$root_disk" /tmp/chroot-bootstrap-nix.sh </dev/null
	rm -f "$rootfs/tmp/chroot-bootstrap-nix.sh"
	echo "$postgres_release_version" >"$rootfs/root/supabase-release"

	# Copy the AMI version into the /etc/supabase-release file
	echo "$postgres_release_version" >"$rootfs/etc/supabase-release"
	chmod 644 "$rootfs/etc/supabase-release"

	# Copy the nvme identification script into /sbin inside the target
	mkdir -p "$rootfs/sbin"
	cp packer/files/ebsnvme-id "$rootfs/sbin/ebsnvme-id"
	chmod +x "$rootfs/sbin/ebsnvme-id"

	# Copy the udev rules for identifying nvme devices into the target
	mkdir -p "$rootfs/etc/udev/rules.d"
	cp packer/files/70-ec2-nvme-devices.rules \
		"$rootfs/etc/udev/rules.d/70-ec2-nvme-devices.rules"

	#Copy custom cloud-init
	rm -f "$rootfs/etc/cloud/cloud.cfg"
	cp packer/files/cloud.cfg "$rootfs/etc/cloud/cloud.cfg"
}

# Ansible runs here on the build host and reaches into the container.
# The nix ansible package bundles the collections the playbook uses, pinned by flake.lock.
function execute_stage1_playbook {
	# A subshell, so these variables don't leak into stage 2.
	# The stage 2 container inherits our environment, and these name paths on the build host.
	# Ansible would then write its log and config to those paths inside the image.
	(
		export ANSIBLE_CONFIG=$scratch/ansible.cfg
		# Keep Ansible's temp files out of root's home directory. They go away with the scratch directory.
		export ANSIBLE_HOME=$scratch/ansible-home
		export ANSIBLE_LOG_PATH=$workdir/ansible-stage1.log
		export ANSIBLE_PIPELINING=True
		# The chroot connection plugin, but with nspawn-exec in place of chroot(8)
		export ANSIBLE_CHROOT_EXE=nspawn-exec

		run_playbook "$PWD/ansible/playbook.yml" /tmp false false "$rootfs" chroot
	)
}

function update_systemd_services {
	# Disable vector service and set timer unit.
	cp -v packer/files/vector.timer "$rootfs/etc/systemd/system/vector.timer"
	rm -f "$rootfs/etc/systemd/system/multi-user.target.wants/vector.service"
	ln -s /etc/systemd/system/vector.timer "$rootfs/etc/systemd/system/multi-user.target.wants/vector.timer"

	# Disable services during first boot.
	rm -f "$rootfs/etc/systemd/system/sysinit.target.wants/apparmor.service"
	rm -f "$rootfs/etc/systemd/system/multi-user.target.wants/postgresql.service"
	rm -f "$rootfs/etc/systemd/system/multi-user.target.wants/salt-minion.service"

	# Disable auditd
	rm -f "$rootfs/etc/systemd/system/multi-user.target.wants/auditd.service"
}

function run_cleanup {
	# Copy cleanup scripts
	cp -v packer/scripts/provision-common.sh "$rootfs/tmp"
	cp -v packer/scripts/cleanup.sh "$rootfs/tmp"
	chmod +x "$rootfs/tmp/cleanup.sh"
	nspawn-exec /dummy-does-not-exist /tmp/cleanup.sh </dev/null
}

function report_container_packages {
	# shellcheck disable=SC2016
	nspawn-exec /dummy-does-not-exist dpkg-query -W -f='${Package}\t${Version}\t${Architecture}\n' </dev/null | LC_COLLATE=C.UTF-8 sort
}

# Runs after the container is stopped so nothing inside it writes to /var/log again.
# We don't zero the free space here like the EC2 build did, because stage 2 trims the filesystems when it is done.
function clean_stage1_system {
	setup_image_logs "$rootfs"

	rm -rf "$rootfs"/var/lib/apt/lists/*
	remove_unwanted_files "$rootfs"
}

function stage1 {
	create_disk_images
	create_partition_table
	attach_disks
	format_disks

	# mmdebstrap only writes into an empty directory, so the other disks are mounted after it.
	mount_root_partition
	bootstrap_rootfs
	mount_other_disks
	create_swapfile
	mount_tmp

	setup_target_environment

	execute_stage1_playbook
	update_systemd_services
	run_cleanup
	report_container_packages

	stop_container "$nspawn_machine"
	clean_stage1_system
}

#################
# Stage 2       #
#################

function stage2 {
	umount "$rootfs/tmp"
	mount_tmp

	# There is no cloud-init datasource to wait for in a container, so keep it from running
	touch "$rootfs/etc/cloud/cloud-init.disabled"

	boot_target

	# The container cleans /tmp as it boots, so copy the build files in afterwards
	mkdir -p "$rootfs/tmp/ansible-playbook"
	cp -r ansible audit-specs "$rootfs/tmp/ansible-playbook/"
	cp -r migrations "$rootfs/tmp/"
	cp packer/scripts/provision-common.sh packer/scripts/nix-provision.sh "$rootfs/tmp/"

	# Nothing in the provisioning reads stdin, see setup_target_environment
	nspawn-exec /dummy-does-not-exist env \
		"NIX_STORE_PATHS=$(jq -cn --argjson paths "$nix_store_paths" '{nix_store_paths: $paths}')" \
		"POSTGRES_MAJOR_VERSION=$postgres_major_version" \
		bash -c 'cd /tmp/ansible-playbook && exec /tmp/nix-provision.sh' \
		</dev/null

	# The log has the disk usage notice, and /tmp is a tmpfs that goes away with the mount
	cp "$rootfs/tmp/ansible.log" "$workdir/ansible-stage2.log"

	stop_container "$nspawn_machine"
	rm -f "$rootfs/etc/cloud/cloud-init.disabled"

	# Free blocks go back to the sparse image files, so they don't take space in the snapshots
	fstrim "$rootfs"
	fstrim "$rootfs/data"
	umount_disks
	detach_disks
}

#################
# Report        #
#################

function report_disk_usage_notice {
	local notice pattern json
	notice=$(grep '^::notice::disk_usage ' "$workdir/ansible-stage2.log" | tail -n 1 || true)
	pattern='^::notice::disk_usage bytes=([0-9]+) human=([0-9]+(\.[0-9]+)?[MGT]?)$'
	if [[ $notice =~ $pattern ]]; then
		disk_usage_bytes=${BASH_REMATCH[1]}
		disk_usage_human=${BASH_REMATCH[2]}
	else
		die "missing or invalid disk usage notice in stage 2 log: '$notice'"
	fi
	echo "::notice::AMI Disk Usage $disk_usage_human $disk_usage_bytes"

	json=$(jq -cnr --arg bytes "$disk_usage_bytes" --arg human "$disk_usage_human" '{$bytes,$human}')
	write_output disk_usage_json "$json"
}

# publish-ami reads this to upload the disks and register the AMI, so the build never needs AWS
function write_metadata {
	jq -n \
		--arg ami_name "$ami_name" \
		--arg aws_arch "$aws_arch" \
		--arg postgres_release_version "$postgres_release_version" \
		--arg git_sha "$git_sha" \
		--arg execution_id "$execution_id" \
		--argjson root_disk_size_gib "$root_disk_size_gib" \
		--argjson data_disk_size_gib "$data_disk_size_gib" \
		'$ARGS.named' >"$workdir/metadata.json"
}

echo "::group::AMI Build: Stage 1"
stage1
echo "::endgroup::"

echo "::group::AMI Build: Stage 2"
stage2
report_disk_usage_notice
echo "::endgroup::"

write_metadata
write_output work_dir "$workdir"
write_output postgres_release_version "$postgres_release_version"
write_output execution_id "$execution_id"
echo "Built the disk images in $workdir, publish them with: publish-ami $workdir"
