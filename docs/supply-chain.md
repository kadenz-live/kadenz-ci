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

The release pipeline does not scan the image for vulnerabilities. Scan it with
your own tooling if you need a gate.

## Releases

- Versions are git tags `vX.Y.Z`. Every push to `main`, the daily run at
  03:00 UTC and a manual dispatch each cut a new patch, publish
  `vX.Y.Z`, `X.Y`, `X`, `latest` and `sha-<gitsha>`, sign the digest, create a
  GitHub Release and update the [changelog](changelog.md).
- The build reuses cached layers. A release without a change to the Dockerfile
  or the entrypoint contains the same software as the one before; it does not by
  itself bring newer packages.

## Pinning

- The Ubuntu base image is pinned by digest.
- Every downloaded binary (actions/runner, gitleaks, hcloud, Trivy) is checked
  against a SHA-256.
- Packages from the Ubuntu, Docker and GitHub CLI apt repositories are not
  pinned; they are the versions current when the layer was built.
- Workflow actions are pinned by commit SHA.
  [Dependabot](https://github.com/kadenz-live/kadenz-ci/blob/main/.github/dependabot.yml)
  proposes new action versions and base image digests.

## Scanner versions

gitleaks `8.21.2` and Trivy `0.70.0` follow the versions of the workflows the
image serves, so that a scan gives the same result on the runner as elsewhere.
Newer upstream releases exist. Trivy 0.70.0 has published advisories fixed in
later releases
([GHSA-mcj4-mphf-j9ff](https://github.com/aquasecurity/trivy/security/advisories/GHSA-mcj4-mphf-j9ff),
[GHSA-8rc5-4fr6-64pw](https://github.com/aquasecurity/trivy/security/advisories/GHSA-8rc5-4fr6-64pw)),
which concern artifacts or plugins from untrusted sources. Do not point it at
such sources, or install a newer Trivy in your job.
