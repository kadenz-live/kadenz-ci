# Security

How [`entrypoint.sh`](https://github.com/kadenz-live/kadenz-ci/blob/main/entrypoint.sh)
and the image protect the runner, and where the limits are.

To report a vulnerability, use
[private vulnerability reporting](https://github.com/kadenz-live/kadenz-ci/security/advisories/new)
(see [`SECURITY.md`](https://github.com/kadenz-live/kadenz-ci/blob/main/SECURITY.md)).

## Users

Jobs run as the unprivileged user `runner` (UID 1001), which has no sudo rights.
The container starts as root only to grant access to a mounted Docker socket and
drops to `runner` before anything is registered or executed. The entrypoint
belongs to root and cannot be changed by jobs.

## Token handling

- The entrypoint restarts itself once without `RUNNER_TOKEN` and `ACCESS_TOKEN`
  in its environment and receives them over a pipe. The runner and its jobs
  neither inherit them nor find them in `/proc`.
- No token is passed on a command line: `config.sh` reads it from the
  environment of that one call, and `curl` reads the authorization header from
  standard input.

Limits: jobs run as the same user as the runner, so they can read the runner's
own registration files, and on a host that allows processes of one user to
inspect each other's memory they could reach what the entrypoint holds.
`config.sh` lies in a folder they can write to, and with `ACCESS_TOKEN` it runs
again after a restart of the same container. Run only workflows you trust, prefer `EPHEMERAL=true`, and give `ACCESS_TOKEN` as little
reach as possible.

## Token lifetime

Registration tokens expire after about an hour, so a container that has been up
longer cannot de-register with its first token.

- With `ACCESS_TOKEN`, the entrypoint mints a removal token when the container
  stops. That token is long-lived and powerful; store it like any other secret
  and rotate it.
- With `EPHEMERAL=true`, the runner de-registers after its job by itself.
- With neither, the runner stays listed as offline until a runner with the same
  name replaces it or you remove it.

Releases up to `v1.0.164` kept the tokens less well protected. Use a newer one,
and replace any `ACCESS_TOKEN` you used with an older release.

## The Docker socket

**Off by default.** Without a mounted socket, jobs cannot use Docker and the
entrypoint grants nothing.

If you mount `/var/run/docker.sock`, every job can control the host's Docker
daemon. That is equivalent to root on the host: a job can start privileged
containers, read other containers and read this container's configuration,
**including `RUNNER_TOKEN` and `ACCESS_TOKEN`**. The protections above do not
apply against it. Mount the socket only on a dedicated host, for repositories
whose workflows you trust.

### Sockets owned by group 0

If the socket belongs to group `root`, the entrypoint does not add `runner` to
that group. It moves the socket to a separate `dockerhost` group
(`DOCKER_SOCK_SYNTHETIC_GID`, default 2375) and grants membership in that group.
This changes the group of the socket on the host as well, until the daemon
creates it again. If the change fails, no access is granted.

## Runner scope

The runner can be registered for one repository or for an organization. A
repository runner limits what a compromised workflow can reach to that
repository.
