## Uninstall Previous Nix Installation (if applicable)

If you previously installed Nix using the Determinate Systems installer, you'll need to uninstall it first:

```bash
sudo /nix/nix-installer uninstall
```

If you installed Nix using a different method, follow the appropriate uninstall procedure for that installation method before proceeding.

## Update Existing Official Nix Installation

If you already have the official Nix installer (not Determinate Systems) installed, you can simply update your configuration instead of reinstalling:

### Step 1: Edit /etc/nix/nix.conf

Extend the following configuration in `/etc/nix/nix.conf`:

```conf
experimental-features = nix-command flakes
extra-substituters = https://nix-postgres-artifacts.s3.dualstack.us-east-1.amazonaws.com
extra-trusted-public-keys = nix-postgres-artifacts:dGZlQOvKcNEjvT7QEAJbcV6b6uk7VF/hWMjhYleiaLI=
```

> [!CAUTION]
> DO NOT add anyone to `trusted-users` in `/etc/nix/nix.conf` as it [grants root without password](https://nix.dev/manual/nix/stable/command-ref/conf-file.html#conf-trusted-users). Instead, add the binary cache to `extra-substituters` and `extra-trusted-public-keys`.

Read about the binary cache in [/nix/docs/binary-cache.md](/nix/docs/binary-cache.md).

### Step 2: Restart the Nix Daemon

After updating the configuration, restart the Nix daemon:

**On macOS:**

```bash
sudo launchctl stop org.nixos.nix-daemon
sudo launchctl start org.nixos.nix-daemon
```

**On Linux (systemd):**

```bash
sudo systemctl restart nix-daemon
```

Your Nix installation is now configured with the proper build caches and should work without substituter errors.

## Install Nix (Fresh Installation)

We'll use the official Nix installer (see also [nix.dev](https://nix.dev/install-nix)) with a custom configuration that includes our build caches and settings. This works on many platforms, including **aarch64 Linux**, **x86_64 Linux**, and **macOS**.

### Step 1: The shared configuration

The settings live in [`ansible/files/nix_installer/nix.conf`](../../ansible/files/nix_installer/nix.conf), the single file used by CI, the AMI, the QEMU image and the Docker images. It enables flakes and adds our build cache. Do not copy it anywhere: the next step uses it in place.

> [!CAUTION]
> DO NOT add anyone to `trusted-users` in `/etc/nix/nix.conf` as it [grants root without password](https://nix.dev/manual/nix/stable/command-ref/conf-file.html#conf-trusted-users). Instead, add the binary cache to `extra-substituters` and `extra-trusted-public-keys`.

Read about the binary cache in [/nix/docs/binary-cache.md](/nix/docs/binary-cache.md).

### Step 2: Install Nix

Run the following commands from the repository root to install the Nix version used everywhere in this repo (CI, images, Docker) with the shared configuration. Version, installer checksum and `nix.conf` settings are defined only in `ansible/files/nix_installer/`:

```bash
. ansible/files/nix_installer/version.env
curl -fsSL "https://releases.nixos.org/nix/nix-$NIX_VERSION/install" -o nix-install
echo "$NIX_INSTALLER_SHA256  nix-install" | sha256sum -c -
sh nix-install --daemon --yes --nix-extra-conf-file ansible/files/nix_installer/nix.conf
```

The checksum check makes sure the installer script is the one we pinned. On macOS, use `shasum -a 256 -c -` instead of `sha256sum -c -`.

This will install Nix with our build caches pre-configured, which should eliminate substituter-related errors.

After you do this, **you must log in and log back out of your desktop
environment** (or restart your terminal session) to get a new login session. This is so that your shell can have
the Nix tools installed on `$PATH` and so that your user shell can see the
extra settings.

You should now be able to do something like the following; try running these
same commands on your machine. Your versions are likely different from the ones shown:

```
$ nix --version
nix (Nix) 2.34.6
```

```
$ nix run nixpkgs#nix-info -- -m
 - system: `"x86_64-linux"`
 - host os: `Linux 5.15.90.1-microsoft-standard-WSL2, Ubuntu, 22.04.2 LTS (Jammy Jellyfish), nobuild`
 - multi-user?: `yes`
 - sandbox: `yes`
 - version: `nix-env (Nix) 2.34.6`
 - channels(root): `"nixpkgs"`
 - nixpkgs: `/nix/var/nix/profiles/per-user/root/channels/nixpkgs`
```

If that worked, you're ready to build.

## Take Nix for a spin

Nix gives you current versions of many tools on any Linux distribution or macOS, and you need very little Nix knowledge to try it. `nix run` fetches a tool and runs it once. Nothing stays on your `$PATH`.

- **Q**: Want the latest Deno?
- **A**: `nix run nixpkgs#deno -- --version`

<!-- break bulletpoints -->

- **Q**: A nice Python application like HTTPie?
- **A**: `nix run nixpkgs#httpie -- --version`

<!-- break bulletpoints -->

- **Q**: Favorite Rust tools like ripgrep and bat?
- **A**: `nix run nixpkgs#ripgrep -- --version` and `nix run nixpkgs#bat -- --version`. fd, hyperfine, and eza are there too.

> **Note**: `nix profile` installs the binaries so you do not need to `nix run` them each time, however this is not recommended. If curious about its use please consult your nearest nix mentor/advanced user.

To learn more about Nix, see [Zero to Nix](https://zero-to-nix.com).
