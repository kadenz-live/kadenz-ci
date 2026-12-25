# kadenz-ci

A self-hosted **GitHub Actions runner image**, published as
**`ghcr.io/kadenz-live/ci`** (`linux/amd64`). It carries the toolchain that jobs
of a Rails, Playwright and infrastructure-as-code project expect to find on a
runner.

The image is **maintained**. Kadenz does not run a self-hosted runner from it at
the moment; it is built, tested and released so that it is ready when one is
needed.

!!! note
    The repository holds no secrets: a Dockerfile, an entrypoint, tests, the
    workflows and these docs.

## Quickstart

1. Create a registration token:

    ```sh
    gh api -X POST repos/<owner>/<repo>/actions/runners/registration-token --jq .token
    ```

2. Start the runner:

    ```sh
    docker run -d --name ci-runner \
      -e RUNNER_URL=https://github.com/<owner>/<repo> \
      -e RUNNER_TOKEN=<registration-token> \
      ghcr.io/kadenz-live/ci:1.0
    ```

3. The runner appears under *Settings → Actions → Runners* and takes jobs with
   `runs-on: [self-hosted, Linux, X64, kadenz-ci]`. It de-registers on
   `docker stop` (see [Security](security.md#token-lifetime) for the limit on
   long-running containers).

This runs **without** access to Docker. Jobs that build images or start
containers need the host's socket, which you have to
[mount on purpose](security.md#the-docker-socket).

Use self-hosted runners for private repositories only; GitHub
[advises against](https://docs.github.com/en/actions/reference/security/secure-use)
attaching them to public ones.

## Image tags

```text
ghcr.io/kadenz-live/ci:vX.Y.Z          # one release (also a git tag and GitHub Release)
ghcr.io/kadenz-live/ci:X.Y             # newest patch of a minor version
ghcr.io/kadenz-live/ci:X               # newest release of a major version
ghcr.io/kadenz-live/ci:latest          # newest release
ghcr.io/kadenz-live/ci:sha-<gitsha>    # newest release built from that commit
```

Every pushed digest is signed; see [Supply chain](supply-chain.md). The list of
included tools is in the
[README](https://github.com/kadenz-live/kadenz-ci#what-is-in-the-image).
