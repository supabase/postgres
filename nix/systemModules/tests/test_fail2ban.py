

def test_fail2ban_service(host):
    assert host.service("fail2ban.service").is_valid
    assert host.service("fail2ban.service").is_running, (
        "Fail2Ban service should be running but failed: {}".format(
            host.run("systemctl status fail2ban.service").stdout
        )
    )
