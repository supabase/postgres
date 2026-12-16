# QEMU artifact

We build a container image that contains a QEMU qcow2 disk image. Container images are a convenient mechanism to ship the disk image to the nodes where they're needed.

Given the size of the image, the first VM using it on a node might take a while to come up, while the image is being pulled down. The image can be pre-fetched to avoid this; we might also switch to other deployment mechanisms in the future.

### Build process

The current AMI process involves a few steps:

1. nix package is build and published using GHA (`.github/workflows/nix-build.yml`)

- this builds Postgres along with the PG extensions we use.

2. "stage1" build (`packer/stage1-nix.pkr.hcl`, invoked via `.github/workflows/ami-release-nix.yml`)

- uses an upstream Ubuntu image to initialize the AMI
- installs and configures the majority of the software that gets shipped as part of the AMI (e.g. gotrue, postgrest, ...)

3. "stage2" build (`packer/stage2-nix.pkr.hcl`, invoked via `.github/workflows/ami-release-nix.yml`)

- uses the image published from (2)
- installs and configures the software that is build and published using nix in (1)
- cleans up build dependencies etc

The QEMU artifact process collapses (2) and (3):

a. nix package is build and published using GHA (`.github/workflows/nix-build.yml`)
b. `nix run .#build-qemu-image <postgres-major-version>` (`nix/packages/build-qemu-image/build-qemu-image.sh`)

- uses the upstream Ubuntu minimal cloud image as the base
- attaches the image as a loop device and boots it as a systemd-nspawn container, so it does not start a VM
- performs the work that was performed as part of the "stage1" and "stage2" builds
- this work is executed using `packer/scripts/qemu-bootstrap-nix.sh`, inside the container
- needs root (the script runs sudo itself), and a Linux host with systemd

While the AMI build uses the EBS Surrogate Packer builder to create a minimal boot environment that it then adds things to, the QEMU build merely adds things to the Ubuntu Cloud Image. As such, it's likely possible to make something more minimal with a bit more work, but this was deemed unnecessary for now. Collapsing Stage1 and Stage2 was done in the interest of iteration speed, as executing them together is much faster than saving an artifact off stage1, booting another VM off it, and then executing stage2.

## Publish image for later use

After `nix run .#build-qemu-image 17`, bundle the generated VM image as a container image with the name `supabase-postgres-test`. Use the newest `working/qemu-*` directory as the build context, like this:

```bash
sudo nerdctl build "$(ls -d working/qemu-* | tail -n 1)" -t supabase-postgres-test:<tag> -f ./Dockerfile-kubernetes
```

Publish the built docker image to a registry of your choosing, and use the published image with e.g. KubeVirt.

## Iterating on image

For faster iteration, it's more convenient to build the image on an ubuntu bare-metal node that's part of the EKS cluster you're using. Build the image in the `k8s.io` namespace in order for it to be available for immediate use on that node.

The build needs Nix and git on the node. Nix provides the other tools, and the node needs systemd for systemd-nspawn.

list of packages installed on the EKS to build images:

```
    apt-get install -y git systemd-container
```

### Dependencies note

Installing `docker.io` on an EKS node might interfere with the k8s setup of the node. You can instead install `nerdctl` and `buildkit`:

```bash
curl -L -O https://github.com/containerd/nerdctl/releases/download/v2.0.0/nerdctl-2.0.0-linux-arm64.tar.gz
tar -xzf nerdctl-2.0.0-linux-arm64.tar.gz
mv ./nerdctl /usr/local/bin/
curl -O -L https://github.com/moby/buildkit/releases/download/v0.17.1/buildkit-v0.17.1.linux-arm64.tar.gz
tar -xzf buildkit-v0.17.1.linux-arm64.tar.gz
mv bin/* /usr/local/bin/
```

You'll need to run buildkit: `buildkitd`
