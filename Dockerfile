# syntax=docker/dockerfile:1.29.0@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
#
# ci - self-hosted GitHub Actions runner image, published as
# ghcr.io/kadenz-live/ci. It carries the toolchain that jobs for a Rails +
# Playwright + infrastructure-as-code project expect to find on a runner
# (default label `kadenz-ci`).
#
# Target platform: linux/amd64 only.

# Ubuntu 24.04 (noble) base, pinned by digest (tag noble-20261214), so a base
# refresh is an explicit, reviewable change. The Playwright system packages
# below use the noble `t64` names.
# Manifest-list digest; buildx selects the linux/amd64 child.
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

# --- Build-time pins -------------------------------------------------------
# Bump version and checksum together (see README "Bumping a tool version").
# Each download is SHA-256 verified before it is used.
ARG RUNNER_VERSION=2.339.1
ARG RUNNER_SHA256=54f810059f43463d2caf9d57fec2fc04fab8f57fd207c6d77be57ff7f07ba11f

ARG GITLEAKS_VERSION=8.21.2
ARG GITLEAKS_SHA256=5bc41815076e6ed6ef8fbecc9d9b75bcae31f39029ceb55da08086315316e3ba

ARG HCLOUD_VERSION=1.72.1
ARG HCLOUD_SHA256=5b2fa697a333166b316444524d0e3763c9f94240d079acdef9519666c6a74a10

ARG TRIVY_VERSION=0.77.0
ARG TRIVY_SHA256=c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6

# Node.js: the major version the consuming workflows set up (26), from
# nodejs.org. The checksum is the line in the release's SHASUMS256.txt.
ARG NODE_VERSION=26.15.1
ARG NODE_SHA256=382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae

# Non-root runner user, per actions-runner convention. UID/GID 1001 keeps it
# clear of the base image's default `ubuntu` user (UID 1000).
ARG RUNNER_USER=runner
ARG RUNNER_UID=1001
ARG RUNNER_GID=1001

ENV DEBIAN_FRONTEND=noninteractive \
    RUNNER_HOME=/home/runner \
    # ruby/setup-ruby + actions/setup-node populate this tree on a self-hosted
    # runner; pre-create with runner ownership so the actions don't try to
    # chown a root-owned path and fail.
    AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache

# --- Base apt layer --------------------------------------------------------
# Grouped by purpose so the next maintainer can tell why each package is here.
# A single RUN keeps the layer count low and the apt cache out of the image.
# `upgrade` brings the packages of the pinned base image up to date; `install`
# alone would leave them at the state of the digest.
RUN set -eux; \
    apt-get update; \
    apt-get upgrade -y --no-install-recommends; \
    apt-get install -y --no-install-recommends \
      # --- runner + generic CI plumbing ---
      ca-certificates \
      curl \
      wget \
      git \
      jq \
      unzip \
      gnupg \
      lsb-release \
      tar \
      xz-utils \
      sudo \
      # gosu drops from the root entrypoint phase to the non-root runner user
      # after the docker-socket GID grant (see entrypoint.sh). Preferred over
      # `su`/`sudo` for an exec-style, signal-transparent privilege drop — the
      # runner stays PID-traceable so the SIGTERM de-register trap still fires.
      # apt (noble universe) keeps it patched via the base-image refresh; no
      # separate SHA pin to maintain.
      gosu \
      # sigstore/cosign-installer shells out to envsubst at install time;
      # gettext-base ships envsubst without the full gettext toolchain.
      gettext-base \
      # --- native-gem build chain. Ruby itself is provided per-job by
      #     ruby/setup-ruby; these are the headers/libs its native gems
      #     (pg, psych/libyaml, ffi, nokogiri, bcrypt, ...) compile against ---
      build-essential \
      pkg-config \
      libpq-dev \
      libyaml-dev \
      libffi-dev \
      libssl-dev \
      zlib1g-dev \
      libreadline-dev \
      libgmp-dev \
      libxml2-dev \
      libxslt1-dev \
      # --- Rails ActiveStorage / image_processing -> libvips backend ---
      libvips42 \
      # --- Playwright chromium system deps (Ubuntu 24.04 noble, time64 ABI).
      #     Source: microsoft/playwright nativeDeps.ts ubuntu24.04-x64-chromium.
      #     Revisit on a new Playwright major. ---
      libasound2t64 \
      libatk-bridge2.0-0t64 \
      libatk1.0-0t64 \
      libatspi2.0-0t64 \
      libcairo2 \
      libcups2t64 \
      libdbus-1-3 \
      libdrm2 \
      libgbm1 \
      libglib2.0-0t64 \
      libnspr4 \
      libnss3 \
      libpango-1.0-0 \
      libx11-6 \
      libxcb1 \
      libxcomposite1 \
      libxdamage1 \
      libxext6 \
      libxfixes3 \
      libxkbcommon0 \
      libxrandr2 \
      # metric-compatible Arial/Times substitutes headless chromium expects;
      # without it Playwright screenshots + DOM measurements drift.
      fonts-liberation \
      # --- python for in-workflow pip installs (ansible-core, ansible-lint) ---
      python3 \
      python3-pip \
      python3-venv \
    ; \
    rm -rf /var/lib/apt/lists/*

# --- Docker CLI + buildx ---------------------------------------------------
# Only the client and plugins. There is no daemon in the image: jobs that need
# Docker require the host's socket to be mounted, which is off by default (see
# README "The Docker socket"). Installed from the official Docker apt
# repository, noble channel.
RUN set -eux; \
    install -m 0755 -d /etc/apt/keyrings; \
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
      -o /etc/apt/keyrings/docker.asc; \
    chmod a+r /etc/apt/keyrings/docker.asc; \
    echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable" \
      > /etc/apt/sources.list.d/docker.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      docker-ce-cli \
      docker-buildx-plugin \
      docker-compose-plugin \
    ; \
    rm -rf /var/lib/apt/lists/*

# --- gh CLI (cli/cli upstream apt repo) ------------------------------------
# Ubuntu's bundled `gh` lags upstream.
RUN set -eux; \
    install -m 0755 -d /etc/apt/keyrings; \
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /etc/apt/keyrings/githubcli-archive-keyring.gpg; \
    chmod a+r /etc/apt/keyrings/githubcli-archive-keyring.gpg; \
    echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends gh; \
    rm -rf /var/lib/apt/lists/*

# --- gitleaks (SHA-256 pinned) ---------------------------------------------
# For workflows that run the binary directly.
RUN set -eux; \
    cd /tmp; \
    curl -fsSL -o gitleaks.tar.gz \
      "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"; \
    echo "${GITLEAKS_SHA256}  gitleaks.tar.gz" | sha256sum -c -; \
    tar -xzf gitleaks.tar.gz gitleaks; \
    install -m 0755 gitleaks /usr/local/bin/gitleaks; \
    rm -f gitleaks gitleaks.tar.gz; \
    gitleaks version

# --- hcloud CLI (SHA-256 pinned) -------------------------------------------
# For infrastructure workflows against Hetzner Cloud.
RUN set -eux; \
    cd /tmp; \
    curl -fsSL -o hcloud.tar.gz \
      "https://github.com/hetznercloud/cli/releases/download/v${HCLOUD_VERSION}/hcloud-linux-amd64.tar.gz"; \
    echo "${HCLOUD_SHA256}  hcloud.tar.gz" | sha256sum -c -; \
    tar -xzf hcloud.tar.gz hcloud; \
    install -m 0755 hcloud /usr/local/bin/hcloud; \
    rm -f hcloud hcloud.tar.gz; \
    hcloud version

# --- trivy (SHA-256 pinned) -------------------------------------------------
# On PATH system-wide, for steps that run `trivy` directly or call
# aquasecurity/trivy-action with `skip-setup-trivy: true`.
RUN set -eux; \
    cd /tmp; \
    curl -fsSL -o trivy.tar.gz \
      "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"; \
    echo "${TRIVY_SHA256}  trivy.tar.gz" | sha256sum -c -; \
    tar -xzf trivy.tar.gz trivy; \
    install -m 0755 trivy /usr/local/bin/trivy; \
    rm -f trivy trivy.tar.gz; \
    trivy --version

# --- Node.js (SHA-256 pinned) ----------------------------------------------
# A `node` on PATH for run steps that call it before, or without,
# actions/setup-node, such as the wrapper of hashicorp/setup-terraform.
# JavaScript actions themselves use the Node bundled with the runner.
RUN set -eux; \
    cd /tmp; \
    curl -fsSL -o node.tar.xz \
      "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz"; \
    echo "${NODE_SHA256}  node.tar.xz" | sha256sum -c -; \
    tar -xJf node.tar.xz -C /usr/local --strip-components=1 --no-same-owner; \
    rm -f node.tar.xz; \
    node --version; \
    npm --version

# --- Non-root runner user --------------------------------------------------
RUN set -eux; \
    groupadd -g "${RUNNER_GID}" "${RUNNER_USER}"; \
    useradd -m -u "${RUNNER_UID}" -g "${RUNNER_GID}" -s /bin/bash "${RUNNER_USER}"; \
    # hosted-toolcache owned by the runner user so setup-ruby/setup-node can
    # write into it without a chown that would fail on a root-owned tree.
    mkdir -p "${AGENT_TOOLSDIRECTORY}"; \
    chown -R "${RUNNER_USER}:${RUNNER_USER}" "${AGENT_TOOLSDIRECTORY}"

# --- actions/runner binary (SHA-256 pinned) --------------------------------
RUN set -eux; \
    mkdir -p "${RUNNER_HOME}/actions-runner"; \
    cd "${RUNNER_HOME}/actions-runner"; \
    curl -fsSL -o runner.tar.gz \
      "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz"; \
    echo "${RUNNER_SHA256}  runner.tar.gz" | sha256sum -c -; \
    tar -xzf runner.tar.gz; \
    rm -f runner.tar.gz; \
    # installdependencies.sh apt-installs the runner's own .NET deps. We run
    # it here (still root) so the runner user never needs sudo at job time.
    ./bin/installdependencies.sh; \
    rm -rf /var/lib/apt/lists/*; \
    chown -R "${RUNNER_USER}:${RUNNER_USER}" "${RUNNER_HOME}"

# --- Entrypoint ------------------------------------------------------------
# Owned by root and not writable by the runner user: it starts as root on every
# container start, so job code must not be able to change it.
COPY --chown=root:root --chmod=0755 entrypoint.sh /usr/local/bin/entrypoint.sh

WORKDIR ${RUNNER_HOME}/actions-runner

# The container starts as root for one reason: if a Docker socket is mounted,
# the entrypoint has to add the runner user to the socket's group, whose GID is
# unknown until then. It drops to the unprivileged `runner` user via `gosu`
# before registering or running anything (RUNNER_ALLOW_RUNASROOT stays unset).
#
# Bake the runner user name into the image env so the entrypoint knows which
# user to gosu-drop to without re-deriving it from /etc/passwd.
ENV RUNNER_USER=${RUNNER_USER}

# The entrypoint registers the runner from RUNNER_URL plus RUNNER_TOKEN or
# ACCESS_TOKEN, keeps both tokens out of job processes and de-registers the
# runner when the container stops. See README "Security notes".
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
