# Nix Matrix CI

## Incident Q/A

Something broke the CI, you need a quick and dirty fix to unblock you as fast as possible, follow these guides.

### **Q:** The eval step is OOM-ing, what should I do?

**A:** The evaluation can be quite costly memory-wise. We use [nix-eval-jobs](https://github.com/NixOS/nix-eval-jobs) to spin up multiple nix evaluations in parallel to speed eval up. The tradeoff is an increased memory consumption compared to a single-process eval.

There are two ways to reduce memory consumption.
Both are flags of the first `github-matrix` call in the `Generate Build Matrix` step of `.github/workflows/nix-ci-per-system.yml`, the one with `--eval-output`.

**Reduce the number of parallel workers** by overriding `--nb-eval-jobs-workers`. By default, `github_matrix.py` spins up one eval instance per CPU. The eval job runs on `blacksmith-32vcpu-ubuntu-2404`, so that means 32 nix eval instances.

```shell
nix run .#github-matrix -- --nb-eval-jobs-workers 16 checks legacyPackages
```

**Reduce the per-worker memory limit** by overriding `--max-memory-size` (in MiB). The default is 3072 (3 GiB). Lowering this value causes nix-eval-jobs to restart workers that exceed the threshold, trading evaluation speed for lower peak memory usage.

```shell
nix run .#github-matrix -- --max-memory-size 2048 checks legacyPackages
```

Both flags can be combined for tighter control over total memory consumption.

## Walkthrough the CI

The `CI` workflow in `.github/workflows/nix-build.yml` builds the Nix artifacts.
It calls `.github/workflows/nix-ci-per-system.yml` once for each system: `aarch64-darwin`, `aarch64-linux` and `x86_64-linux`.
Each system runs on its own, so its builds start as soon as its own eval finishes.
The `CI ✅` job fails unless every system succeeded.

Each system's run has these steps:

1. Eval
2. Leaf builds, then the rest of the builds
3. Checks
4. AMIs, container images and the QEMU image
5. Version diff, on pull requests only

### Step 1: Eval

This job evaluates the system's `legacyPackages` and `checks` flake outputs with [nix-eval-jobs](https://github.com/NixOS/nix-eval-jobs).
It keeps only the jobs that are not in the binary cache yet, and splits them into three matrices for the jobs that follow:

- **Leaf packages**: packages that don't need any other package from this run.
- **Packages**: packages that need another package from this run.
- **Checks**: everything under `checks`.

Most of the code lives in the `nix/packages/github-matrix/github_matrix.py` script.
The `Generate Build Matrix` step runs it through `nix run .#github-matrix`, and the job outputs hold the three matrices.

The script also picks a runner for each job in `get_runner_for_package`:

| Package         | Linux                           | Darwin                       |
| --------------- | ------------------------------- | ---------------------------- |
| Large           | `blacksmith-32vcpu-ubuntu-2404` | `blacksmith-12vcpu-macos-26` |
| Everything else | `blacksmith-8vcpu-ubuntu-2404`  | `blacksmith-6vcpu-macos-26`  |

A package is large when it requires the `big-parallel` system feature.

### Step 2: Leaf builds, then the rest of the builds

These jobs run `nix build` on each package in their matrix and push the result to the Nix binary cache.
The leaf packages build first.
The rest of the packages wait for them, so they get those dependencies from the cache instead of building them again.

### Step 3: Checks

This job builds each check in the checks matrix, in the same way as the builds.
It runs after the builds, so the checks can use the packages from the cache.

### Step 4: AMIs, container images and the QEMU image

Once the builds are done, three more workflows start:

- `testinfra-ami-build.yml` builds an AMI for each PostgreSQL major in `ansible/vars.yml` and runs testinfra on it. It runs on both Linux systems.
- `docker-image-test.yml` builds and tests the container images. It runs on `aarch64-linux` only.
- `qemu-image-build.yml` builds the QEMU image. It runs on `aarch64-linux` only.

The AMIs don't wait for the checks.

The AMI build uses the `nix/packages/build-ami/build-ami.sh` script to make an AMI based on Ubuntu Noble. The image is built in two stages, and a single `build-ami` call builds both, wrapping each stage in its own GitHub Actions log group.

`build-ami` takes build inputs through its CLI, with `AWS_REGION` and standard AWS credentials supplied through the environment. It reads the release version from its packaged `ansible/postgres_release.yml` and constructs the Packer arguments for both stages:

```bash
export AWS_REGION=us-east-1
nix run .#build-ami -- --arch arm64 --postgres-major-version 17 --git-sha <source-sha>
```

With `CI=true`, `GITHUB_RUN_ID` is required and the execution ID is `<postgres-major-version>-<arch>-<GITHUB_RUN_ID>` (for example `17-arm64-123`), matching the workflow cleanup commands. Local builds use `<postgres-major-version>-<arch>-<source-sha>`. Stage 2 defaults to installing packages from the source SHA; `--packages-git-sha` selects a different package revision. Before stage 1 starts, the script evaluates `site-env` from `github:supabase/postgres/<packages-sha>` for stage 2, so that SHA must be pushed to GitHub even for a local build. Stage 2 also reads the disk usage notice from `/tmp/ansible-stage2.log` and fails if it is missing.

Architecture-specific Packer var files supply the instance type. The script builds the AMI name itself as `supabase-postgres-<AWS arch>-<postgres-version>`, where `<postgres-version>` is the release version from `ansible/postgres_release.yml`. Unless `AMI_RELEASE=true` is set, as the release AMI workflow does, the version gets a `-g<short source SHA>` suffix (the first 12 characters of `--git-sha`), which marks the build as a non-release build. The stage 1 name also gets a `-stage-1` suffix. The input hash is not part of the name; it is stored in the `inputHash` tag. The `postgresVersion` tag carries the same suffixed version, with a `-stage1` suffix on stage 1 AMIs.

See [`build-ami.sh`](../packages/build-ami/build-ami.sh) for the CLI options. `RUNNER_DEBUG=1` enables Packer debug logging. On error Packer cleans up its resources (instance, volumes, snapshots), both in CI and in non-interactive local runs. Only a local run with stdin attached to a terminal prompts for what to do instead. Outputs are written to $GITHUB_OUTPUT when it is set.

### Step 5: Version diff

On pull requests, this job compares the package versions in the PR with those in its base commit.
The `📦Post version diff comment` job in `nix-build.yml` posts the result as a PR comment.
A failure here doesn't fail CI.
