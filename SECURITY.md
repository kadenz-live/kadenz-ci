# Security Policy

## Reporting a vulnerability

Please report suspected vulnerabilities through GitHub's
**[private vulnerability reporting](https://github.com/kadenz-live/kadenz-ci/security/advisories/new)**
for this repository. Do **not** open a public issue for security-relevant
findings; private reporting gives room to assess and fix before disclosure.

Please include the image tag or digest you tested, what you observed and how you
run the container. Reports are acknowledged as quickly as possible, and you are
kept informed through the advisory.

## Supported versions

The image is maintained with a rolling patch cadence. Fixes ship in the newest
release and are not backported.

| Version | Supported |
| --- | --- |
| Newest release (`:latest`, newest `:X.Y` / `:vX.Y.Z`) | Yes |
| Older releases | No, move to the newest one |

## Hardening documentation

The security model of the image (token handling, de-registration, the Docker
socket) is described on the
**[security page](https://kadenz-live.github.io/kadenz-ci/security/)**.

Verify image signatures before use; the
[supply-chain page](https://kadenz-live.github.io/kadenz-ci/supply-chain/) has the
`cosign verify` command.
