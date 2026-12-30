# Configuration

The container is configured through environment variables. The source of truth
is [`entrypoint.sh`](https://github.com/kadenz-live/kadenz-ci/blob/main/entrypoint.sh).

## Required

| Variable | Description |
| --- | --- |
| `RUNNER_URL` | Where to register: `https://github.com/<owner>` for an organization runner, `https://github.com/<owner>/<repo>` for a repository runner. There is no default. |
| `RUNNER_TOKEN` | **Registration token**, valid for about an hour. Not needed if `ACCESS_TOKEN` is set. |
| `ACCESS_TOKEN` | GitHub token that may manage self-hosted runners: a fine-grained token with only "Administration: write" on the one repository (repository runner) or "Self-hosted runners: write" of the organization (organization runner), owned by an admin. The entrypoint mints registration and removal tokens with it. See [Security](security.md#token-lifetime). |

One of `RUNNER_TOKEN` and `ACCESS_TOKEN` has to be set.

## Optional

| Variable | Default | Description |
| --- | --- | --- |
| `RUNNER_NAME` | container hostname | Runner name shown in GitHub. |
| `RUNNER_LABELS` | `kadenz-ci` | Comma-separated **extra** labels; `self-hosted`, `Linux` and `X64` are always applied. |
| `RUNNER_GROUP` | `Default` | Runner group. |
| `RUNNER_WORKDIR` | `_work` | Work directory, relative to the runner installation. |
| `EPHEMERAL` | `false` | `true` registers with `--ephemeral`: the runner takes one job and de-registers itself. |
| `RUNNER_GRACEFUL_STOP_TIMEOUT` | `5` | Seconds to wait for the listener before de-registering on stop. Keep it below the container's stop grace period (Docker: 10 s) and raise both together. |
| `DOCKER_SOCK` | `/var/run/docker.sock` | Where the entrypoint looks for a mounted Docker socket. |
| `DOCKER_SOCK_SYNTHETIC_GID` | `2375` | Group ID used when the socket belongs to group 0, see [Security](security.md#sockets-owned-by-group-0). |

## Set by the image

| Variable | Value | Purpose |
| --- | --- | --- |
| `RUNNER_USER` | `runner` | Unprivileged user (UID/GID 1001) that runs the runner and its jobs. |
| `RUNNER_HOME` | `/home/runner` | The runner is installed in `$RUNNER_HOME/actions-runner`. |
| `AGENT_TOOLSDIRECTORY` | `/opt/hostedtoolcache` | Tool cache used by `ruby/setup-ruby`, `actions/setup-node` and similar. |

## Behaviour

- The runner is registered with `--unattended --replace --disableupdate`. The
  version stays the one in the image; GitHub stops assigning jobs to runners
  that stay
  [outdated](https://docs.github.com/en/actions/reference/runners/self-hosted-runners),
  so pull new images regularly.
- If `config.sh` rejects a supplied `RUNNER_TOKEN` and `ACCESS_TOKEN` is set, the
  entrypoint mints a new token and retries once.
- A restarted container that still has a configuration from its earlier start
  registers again (with `ACCESS_TOKEN`) or reuses it (without).
- The container exits with the runner's exit code.
