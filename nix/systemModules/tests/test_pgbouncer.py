def test_pgbouncer_service(host):
    service = host.service("pgbouncer.service")
    assert service.is_valid
    assert service.is_running, "pgbouncer should be running but failed: {}".format(
        host.run("systemctl status pgbouncer.service").stdout
    )


def test_pgbouncer_user_groups(host):
    user = host.user("pgbouncer")
    assert user.exists
    assert "postgres" in user.groups
    assert "ssl-cert" in user.groups


def test_pgbouncer_listens(host):
    assert host.socket("tcp://0.0.0.0:6543").is_listening


def test_pgbouncer_includes_are_loaded(host):
    config = host.file("/etc/pgbouncer/pgbouncer.ini").content_string
    for name in ("generated-optimizations", "custom-overrides", "ssl-config"):
        assert f"%include /etc/pgbouncer-custom/{name}.ini" in config


def test_pgbouncer_custom_files_are_writable_by_adminapi(host):
    # adminapi rewrites these, so they must be real group-writable files
    # and not read-only links into the nix store.
    for name in ("generated-optimizations", "custom-overrides", "ssl-config"):
        f = host.file(f"/etc/pgbouncer-custom/{name}.ini")
        assert f.is_file
        assert not f.is_symlink
        assert f.user == "pgbouncer"
        assert f.mode == 0o664
    ssl = host.file("/etc/pgbouncer-custom/ssl-config.ini")
    assert "client_tls_sslmode = allow" in ssl.content_string


def test_pgbouncer_userlist(host):
    f = host.file("/etc/pgbouncer/userlist.txt")
    assert f.is_file
    assert f.user == "pgbouncer"
    assert f.mode == 0o600
