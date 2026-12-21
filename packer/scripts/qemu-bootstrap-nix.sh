#!/usr/bin/env bash

set -o errexit
set -o pipefail
set -o xtrace

# shellcheck source=/dev/null
source /tmp/provision-common.sh

#################
# stage1 things #
#################

function install_packages {
	packages=(
		arptables
		e2fsprogs
		ebtables
		gpg
		iptables
		less
		locales
		logrotate
		nfs-common
		software-properties-common
		ufw
	)
	apt-get install --yes "${packages[@]}"
	install_ansible
}

function execute_playbook {
	run_playbook ./ansible/playbook.yml /mnt/tmp false true localhost local
}

#################
# stage2 things #
#################

function execute_stage2_playbook {
	run_playbook ./ansible/playbook.yml /tmp true true localhost local --extra-vars "$NIX_STORE_PATHS"
}

function check_supa_tripwire {
	[[ -z ${SUPA_TRIPWIRE_URL:-} ]] || test -x /usr/local/bin/supa-tripwire
}

function clean_legacy_things {
	# removes things that are bundled for legacy reasons, but we can start without for our newer artifacts
	apt-mark auto zlib1g zlib1g-dev
	apt-get purge --yes kong
}

function clean_system {
	# The shipped image should start services when packages are installed
	rm -f /usr/sbin/policy-rc.d

	# we do not want to ship an initialized DB as this is performed as needed
	mkdir -p /db/template
	mv /data/pgdata /db/template

	# The data disk isn't shipped, so anything else left on it would be lost
	if find /data -mindepth 1 -maxdepth 1 ! -name lost+found | grep -q .; then
		echo "Unexpected files on /data, they would not be in the image:" >&2
		ls -la /data >&2
		exit 1
	fi
	cloud-init clean --logs

	# Copy cleanup scripts
	chmod +x /tmp/cleanup-qemu.sh
	/tmp/cleanup-qemu.sh

	setup_image_logs

	remove_unwanted_files

	# Ensure that PasswordAuthentication is off
	# From chroot-boostrap-nix.sh
	disable_sshd_passwd_auth

	if ! grep -qE "^PasswordAuthentication\s+no" /etc/ssh/sshd_config; then
		echo "ERROR: PasswordAuthentication is not disabled in sshd_config"
		exit 1
	fi
}

#################
# stage1 things #
#################

ARCH=$(dpkg --print-architecture)
: "${ARCH:?Failed to detect architecture}"
# shellcheck source=/dev/null
CODENAME=$(source /etc/os-release && echo "$VERSION_CODENAME")
: "${CODENAME:?Failed to detect OS codename}"

setup_apt
add_apt_mirror_fallback
block_service_starts
disable_initramfs_resume
update_and_upgrade_apt
install_packages
setup_postgesql_env
setup_locale
execute_playbook

#################
# stage2 things #
#################

install_nix
execute_stage2_playbook
check_supa_tripwire
clean_legacy_things
clean_system
clean_nix
cleanup_apt
report_packages
report_disk_usage
