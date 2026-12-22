def test_gotrue_service(host):
    assert host.service("gotrue.service").is_valid
    assert host.service("gotrue.service").is_running, (
        "Auth service should be running but failed: {}".format(
            host.run("systemctl status gotrue.service").stdout
        )
    )
