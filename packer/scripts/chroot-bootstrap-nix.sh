#!/usr/bin/env bash
#
# This script runs inside the booted systemd-nspawn build container.
# It installs grub and its configuration file.
#

set -o errexit
set -o pipefail
set -o xtrace

# shellcheck source=/dev/null
source /tmp/provision-common.sh

function clean_apt_cache {
	apt-get clean
	apt-get autoremove --purge --yes
}

function install_initial_packages {
	local packages=(
		e2fsprogs
		initramfs-tools
	)
	# Install various packages needed for a booting system (with mirror fallback)
	if [[ $ARCH == amd64 ]]; then
		# Do not configure grub during package install
		echo 'grub-pc grub-pc/install_devices_empty select true' | debconf-set-selections
		echo 'grub-pc grub-pc/install_devices select' | debconf-set-selections
		packages+=(
			linux-aws
			grub-pc
		)
	else
		packages+=(
			dosfstools
		)
	fi

	packages+=(
		acpid
		apparmor
		apparmor-utils
		auditd
		bzip2
		cloud-init
		ec2-hibinit-agent
		ec2-instance-connect
		hibagent
		ncurses-term
		ssh-import-id
		sudo
		wget
		# debootstrap installed systemd without the packages it recommends.
		# The Packer build got these from those recommends.
		networkd-dispatcher
		systemd-resolved
		systemd-timesyncd
	)

	# systemd-timesyncd and systemd-resolved make their users with the next free system id, which depends on what was installed before them.
	# Make the users first with the ids they have in the Packer AMI and the qemu image, so the packages keep them.
	groupadd --system --gid 997 systemd-timesync
	useradd --system --uid 997 --gid systemd-timesync --home-dir / --shell /usr/sbin/nologin \
		--comment "systemd Time Synchronization" systemd-timesync
	groupadd --system --gid 992 systemd-resolve
	useradd --system --uid 992 --gid systemd-resolve --home-dir / --shell /usr/sbin/nologin \
		--comment "systemd Resolver" systemd-resolve

	if ! apt-get install --yes "${packages[@]}"; then
		echo "FATAL: Failed to install standard packages"
		exit 1
	fi

	packages=(
		at
		cron
		fail2ban
		git
		less
		locales
		logrotate
		openssh-server
		python3-systemd
		ufw
	)
	if [[ $ARCH == arm64 ]]; then
		packages+=(
			cloud-guest-utils
			fdisk
			grub-efi-arm64
			efibootmgr
			# linux-aws is installed separately between amd64 and arm64 because of --no-install-recommends is needed for arm64
			# otherwise we bring in grub-efi-arm64-signed which fails to boot
			linux-aws
		)
	fi

	if ! apt-get install --yes --no-install-recommends "${packages[@]}"; then
		echo "FATAL: Failed to install extra packages"
		exit 1
	fi
}

function setup_grub {
	cat >/etc/default/grub <<-EOF
		GRUB_DEFAULT=0
		GRUB_TIMEOUT=0
		GRUB_TIMEOUT_STYLE="hidden"
		GRUB_DISTRIBUTOR="Supabase postgresql"
		GRUB_CMDLINE_LINUX_DEFAULT="nomodeset console=tty1 console=ttyS0 ipv6.disable=0 transparent_hugepage=never"
	EOF

	if [[ $ARCH == arm64 ]]; then
		rm -rf /etc/grub.d/30_os-prober
		sleep 1
	fi
	# grub-install guesses its platform from the running system, and in a container it guesses wrong on amd64.
	# So name the target there.
	# A container also has no EFI variables, so on arm64 skip writing the boot entry.
	# A new instance has its own variables, and boots through the fallback copy in EFI/BOOT.
	local grub_install=(grub-install)
	if [[ $ARCH == arm64 ]]; then
		grub_install+=(--no-nvram)
	else
		grub_install+=(--target=i386-pc)
	fi
	"${grub_install[@]}" "${ROOT_DISK:?}" && update-grub
}

# skip fsck for first boot
function disable_fsck {
	touch /fastboot
}

# Don't request hostname during boot but set hostname
function setup_hostname {
	# Set the static hostname
	echo "ubuntu" >/etc/hostname
	chmod 644 /etc/hostname

	# Update netplan configuration to not send hostname
	cat >/etc/netplan/01-hostname.yaml <<-EOF
		network:
		  version: 2
		  ethernets:
		    eth0:
		      dhcp4: true
		      dhcp4-overrides:
		        send-hostname: false
	EOF
	# Set proper permissions for netplan security
	chmod 600 /etc/netplan/01-hostname.yaml
}

# Set options for the default interface
function setup_eth0_interface {
	cat >/etc/netplan/eth0.yaml <<-EOF
		network:
		  version: 2
		  ethernets:
		    eth0:
		      dhcp4: true
	EOF
	# Set proper permissions for netplan security
	chmod 600 /etc/netplan/eth0.yaml
}

function create_admin_account {
	groupadd admin
}

function set_default_target {
	rm -f /etc/systemd/system/default.target
	ln -s /lib/systemd/system/multi-user.target /etc/systemd/system/default.target
}

# Remove policy-rc.d so services start normally on boot
function enable_services {
	rm -f /usr/sbin/policy-rc.d
}

ARCH=$(dpkg --print-architecture)
: "${ARCH:?Failed to detect architecture}"

block_service_starts
setup_apt
update_and_upgrade_apt
install_initial_packages
setup_locale
setup_postgesql_env
setup_grub
setup_hostname
create_admin_account
set_default_target
setup_eth0_interface
disable_sshd_passwd_auth
disable_fsck
clean_apt_cache
enable_services
