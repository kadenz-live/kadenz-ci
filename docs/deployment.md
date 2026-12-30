# Deployment patterns

The examples run without access to Docker. If your jobs need it, read
[the Docker socket](security.md#the-docker-socket) first, then add the lines
marked as optional.

## Docker Compose

```yaml
services:
  ci-runner:
    image: ghcr.io/kadenz-live/ci:1.0     # newest 1.0.x patch
    pull_policy: always
    restart: unless-stopped
    environment:
      RUNNER_URL: https://github.com/<owner>/<repo>
      RUNNER_NAME: ci-runner-1
      ACCESS_TOKEN: ${ACCESS_TOKEN}       # mints registration and removal tokens
      # EPHEMERAL: "true"                 # one job per registration
      # RUNNER_GRACEFUL_STOP_TIMEOUT: "60"
    # stop_grace_period: "90s"            # keep above the value above
    # --- optional: Docker for jobs; gives jobs root on the host ---
    # network_mode: host                  # reach ports of service containers
    # volumes:
    #   - /var/run/docker.sock:/var/run/docker.sock
```

`restart: unless-stopped` starts the **same** container again, so with
`EPHEMERAL` the next job still finds the files of the one before. For a clean
machine per job, create the container anew each time, as the systemd unit below
does.

## systemd

```ini
# /etc/systemd/system/ci-runner.service
[Unit]
Description=GitHub Actions runner (container)
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Restart=always
RestartSec=5
# Longer than the container's stop timeout, so de-registration can finish.
TimeoutStopSec=120
# RUNNER_URL=... and ACCESS_TOKEN=... live here, readable by root only (0600).
EnvironmentFile=/etc/ci-runner/runner.env
ExecStartPre=-/usr/bin/docker rm -f ci-runner
ExecStartPre=/usr/bin/docker pull ghcr.io/kadenz-live/ci:1.0
ExecStart=/usr/bin/docker run --name ci-runner \
  --env-file /etc/ci-runner/runner.env \
  --env RUNNER_GRACEFUL_STOP_TIMEOUT=60 \
  --stop-timeout 90 \
  ghcr.io/kadenz-live/ci:1.0
ExecStop=/usr/bin/docker stop --time 90 ci-runner

[Install]
WantedBy=multi-user.target
```

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now ci-runner.service
```

## Verify before you run

Both examples follow the `1.0` tag. If only checked images may run on a host,
[verify the signature](supply-chain.md#verify-the-signature) and put the verified
digest in place of the tag.
