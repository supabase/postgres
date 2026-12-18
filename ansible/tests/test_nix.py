import pytest


@pytest.fixture(scope="module", autouse=True)
def run_ansible(run_ansible_playbook):
    run_ansible_playbook("nix.yaml", verbose=True)


def test_nix_service(host):
    assert host.service("nix-daemon.service").is_running


def test_fail2ban_service(host):
    # Deployed by system-manager from nix/systemModules/fail2ban.nix
    assert host.service("fail2ban.service").is_running, (
        "Fail2Ban service should be running but failed: {}".format(
            host.run("systemctl status fail2ban.service").stdout
        )
    )
