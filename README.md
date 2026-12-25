# kadenz-ci

[![Build image](https://github.com/kadenz-live/kadenz-ci/actions/workflows/build.yml/badge.svg)](https://github.com/kadenz-live/kadenz-ci/actions/workflows/build.yml)
[![Test](https://github.com/kadenz-live/kadenz-ci/actions/workflows/test.yml/badge.svg)](https://github.com/kadenz-live/kadenz-ci/actions/workflows/test.yml)
[![Docs](https://github.com/kadenz-live/kadenz-ci/actions/workflows/pages.yml/badge.svg)](https://kadenz-live.github.io/kadenz-ci/)
[![Release](https://img.shields.io/github/v/release/kadenz-live/kadenz-ci?logo=github)](https://github.com/kadenz-live/kadenz-ci/releases/latest)
[![Image](https://img.shields.io/badge/ghcr.io-kadenz--live%2Fci-0db7ed?logo=docker&logoColor=white)](https://github.com/kadenz-live/kadenz-ci/pkgs/container/ci)
[![License: MIT](https://img.shields.io/github/license/kadenz-live/kadenz-ci)](LICENSE)

A self-hosted **GitHub Actions runner image**, published as
**`ghcr.io/kadenz-live/ci`** (`linux/amd64`). It carries the toolchain that jobs
of a Rails, Playwright and infrastructure-as-code project expect to find on a
runner: a build chain for native gems, the Chromium system libraries, the Docker
CLI, gitleaks, Trivy and the Hetzner Cloud CLI.

The image is **maintained**. Kadenz does not run a self-hosted runner from it at
the moment; it is built, tested and released so that it is ready when one is
needed. Releases were paused for a short time in December 2026, see the
[changelog](CHANGELOG.md).

Full documentation: **<https://kadenz-live.github.io/kadenz-ci/>**.

## Quickstart

```sh
docker run -d --name ci-runner \
  -e RUNNER_URL=https://github.com/<owner>/<repo> \
  -e RUNNER_TOKEN=<registration-token> \
  ghcr.io/kadenz-live/ci:1.0
```

Get a registration token from *Settings → Actions → Runners*, or with
`gh api -X POST repos/<owner>/<repo>/actions/runners/registration-token --jq .token`.
The runner takes jobs labelled `runs-on: [self-hosted, Linux, X64, kadenz-ci]`
and de-registers when the container stops.

Use self-hosted runners for private repositories only. GitHub
[advises against](https://docs.github.com/en/actions/reference/security/secure-use)
attaching them to public ones, where a pull request can run code on your host.

## Configuration

| Variable | Default | Description |
| --- | --- | --- |
| `RUNNER_URL` | required | `https://github.com/<owner>` (organization) or `https://github.com/<owner>/<repo>` (repository). |
| `RUNNER_TOKEN` | | Registration token, valid for about an hour. Required unless `ACCESS_TOKEN` is set. |
| `ACCESS_TOKEN` | | GitHub token that may manage self-hosted runners; the entrypoint mints registration and removal tokens with it. |
| `RUNNER_LABELS` | `kadenz-ci` | Extra labels, comma-separated. |
| `EPHEMERAL` | `false` | `true`: take one job, then de-register. |

All variables: [configuration reference](https://kadenz-live.github.io/kadenz-ci/configuration/).

## The Docker socket

**Off by default.** The image contains the Docker CLI but no daemon, and nothing
grants access to one unless you mount it:

```sh
-v /var/run/docker.sock:/var/run/docker.sock
```

Mount it only if your jobs build images or start containers. Every job can then
control the host's Docker daemon, which amounts to root on the host, and can
read the container's configuration including the tokens you passed to it. See
[Security](https://kadenz-live.github.io/kadenz-ci/security/#the-docker-socket).

## Image tags

```text
ghcr.io/kadenz-live/ci:vX.Y.Z          # one release
ghcr.io/kadenz-live/ci:X.Y             # newest patch of a minor version
ghcr.io/kadenz-live/ci:X               # newest release of a major version
ghcr.io/kadenz-live/ci:latest          # newest release
ghcr.io/kadenz-live/ci:sha-<gitsha>    # newest release built from that commit
```

Pin a digest if you need exactly the same bytes every time.

[`build.yml`](.github/workflows/build.yml) builds and releases on every push to
`main`, daily at 03:00 UTC and on manual dispatch, each time as a new patch
version. The daily and manual runs build without the layer cache and upgrade the
Ubuntu packages, so they carry the fixes published since the last build. The
pinned downloads change only through a change in this repository. Every image is
scanned with Trivy before it is pushed; a CRITICAL finding with a fix stops the
release.

**Verify the signature** before you run an image (Cosign 3):

```sh
cosign verify \
  --certificate-identity https://github.com/kadenz-live/kadenz-ci/.github/workflows/build.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/kadenz-live/ci:1.0
```

Use a release newer than `v1.0.164`: later ones keep the runner and removal
tokens better protected inside the container.

## What is in the image

| Component | Version | Why |
| --- | --- | --- |
| Ubuntu | 24.04, pinned by digest | Base image. |
| actions/runner | `2.339.1` (SHA-256 pinned) | The runner agent. |
| gitleaks | `8.21.2` (SHA-256 pinned) | Secret scanning. |
| Trivy | `0.77.0` (SHA-256 pinned) | Vulnerability scanning. |
| hcloud CLI | `1.72.1` (SHA-256 pinned) | Hetzner Cloud workflows. |
| Docker CLI, buildx, compose | Docker apt repository | Image builds and service containers, daemon from the host. |
| gh CLI | GitHub CLI apt repository | Workflow and pull request automation. |
| Node.js and npm | `26.15.1` from nodejs.org (SHA-256 pinned) | For run steps that call `node` without `actions/setup-node`. |
| libvips | Ubuntu package | Image processing (`ruby-vips`). |
| Chromium system libraries, `fonts-liberation` | Ubuntu packages | Playwright without `--with-deps`. |
| Native-gem build chain, Python 3, `jq`, `git`, `curl` | Ubuntu packages | General CI plumbing. |

Ruby, Terraform, tflint, Ansible, checkov, cosign and syft are not included; jobs bring them through `setup-*` actions or action containers.

gitleaks deliberately follows the version used by the workflows the image
serves, not the newest upstream release; see
[Supply chain](https://kadenz-live.github.io/kadenz-ci/supply-chain/#scanner-versions).

## Security notes

- Jobs run as the unprivileged user `runner`. The container starts as root only
  to grant access to a mounted Docker socket.
- Tokens are never passed on a command line, and the runner and its jobs do not
  inherit them.
- The runner is de-registered on stop. Without `ACCESS_TOKEN` this only works in
  the first hour; `EPHEMERAL=true` avoids the problem.

Details and remaining limits: [Security](https://kadenz-live.github.io/kadenz-ci/security/).
Report vulnerabilities as described in [SECURITY.md](SECURITY.md).

## Bumping a tool version

1. Change the version **and** its SHA-256 in the [`Dockerfile`](Dockerfile),
   taking the checksum from the project's own release page.
2. For gitleaks, change the version together with the workflows that use it, so
   that both report the same findings.
3. Open a pull request. [`test.yml`](.github/workflows/test.yml) builds the image
   and checks the versions; merging releases it.

The base image digest and the actions are updated by
[Dependabot](.github/dependabot.yml). The runner does not update itself, and
GitHub stops assigning jobs to runners that stay outdated, so take new runner
releases promptly.

## License

[MIT](LICENSE)
