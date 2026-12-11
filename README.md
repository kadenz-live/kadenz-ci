# kadenz-ci

**The runner image is retired. The repository is still active.**

This repository built `ghcr.io/kadenz-live/ci`, a self-hosted GitHub Actions
runner image for the Kadenz CI pool. The self-hosted runners it ran on were
decommissioned on 2026-12-11. Kadenz CI now uses GitHub-hosted runners, and
nothing deploys this image any more.

## What this repository is for

The repository stays active. It is kept for:

- the source history and releases of the retired image,
- the changelog and the retirement notice published on [GitHub Pages](https://kadenz-live.github.io/kadenz-ci/),
- security reports about the published images or the history.

## Image status

- No further builds or releases. The last release is
  [v1.0.164](https://github.com/kadenz-live/kadenz-ci/releases/tag/v1.0.164).
- Published images and releases stay available, but they receive **no security
  updates**. Do not start new runners from them.
- The Dockerfile, entrypoint, tests, build workflow and operating docs are in
  the git history. The v1.0.164 tag is the last complete state:

  ```sh
  git checkout v1.0.164
  ```

## Reusing the image

Treat a revival as a new project: update the pinned base image and tools,
rebuild, and review the entrypoint's handling of the Docker socket and runner
tokens before registering a runner.

## License

[MIT](LICENSE)
