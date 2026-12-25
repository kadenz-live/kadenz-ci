# Supply chain

## Verify the signature

The build workflow signs the pushed **digest** with Cosign keyless: a short-lived
certificate bound to this repository and workflow, recorded in the public Rekor
log. Verify with Cosign 3 before you run an image:

```sh
cosign verify \
  --certificate-identity https://github.com/kadenz-live/kadenz-ci/.github/workflows/build.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/kadenz-live/ci:1.0
```

## SBOM and provenance

BuildKit attaches an SBOM and SLSA build provenance to the image:

```sh
docker buildx imagetools inspect ghcr.io/kadenz-live/ci:latest --format '{{ json .SBOM }}'
docker buildx imagetools inspect ghcr.io/kadenz-live/ci:latest --format '{{ json .Provenance }}'
```

## Vulnerability scan

Before an image is pushed, the pipeline scans it with the Trivy binary pinned in
the image ([`scripts/scan-image.sh`](https://github.com/kadenz-live/kadenz-ci/blob/main/scripts/scan-image.sh));
pull requests run the same scan. The job summary lists the findings. A CRITICAL
finding that has a fix stops the build, and there is no ignore list. Other
findings do not stop a release: check the summary, or scan with your own rules.

## Releases

- Versions are git tags `vX.Y.Z`. Every push to `main`, the daily run at
  03:00 UTC and a manual dispatch each cut a new patch, publish
  `vX.Y.Z`, `X.Y`, `X`, `latest` and `sha-<gitsha>`, sign the digest, create a
  GitHub Release and update the [changelog](changelog.md).
- The daily and manual runs build without the layer cache, so apt packages are
  fetched and upgraded again. A push to `main` may reuse cached layers.

## Pinning

- The Ubuntu base image is pinned by digest.
- Every downloaded archive (actions/runner, Node.js, gitleaks, hcloud, Trivy) is
  checked against a SHA-256.
- Packages from the Ubuntu, Docker and GitHub CLI apt repositories are not
  pinned; they are the versions current when the layer was built, including
  upgrades of the packages in the base image.
- Workflow actions are pinned by commit SHA.
  [Dependabot](https://github.com/kadenz-live/kadenz-ci/blob/main/.github/dependabot.yml)
  proposes new action versions and base image digests.

## Scanner versions

gitleaks `8.21.2` follows the version of the workflows the image serves, so that
a scan gives the same result on the runner as elsewhere; newer upstream releases
exist. Trivy is kept current because of its own security fixes, so it can differ
from the version a workflow installs itself.
