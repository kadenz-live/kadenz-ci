#!/usr/bin/env bash
#
# Entrypoint for the ci self-hosted GitHub Actions runner image.
#
# Two-phase by design:
#
#   PHASE 1 (root) - runs only while the container is still root. If a host
#   Docker socket is mounted, it grants the non-root `runner` user access to it
#   by adding `runner` to a group matching the socket's host GID (unknowable at
#   image build time). It then drops to `runner` via `gosu` and re-executes this
#   script. Without a mounted socket, the default, there is nothing to grant.
#
#   PHASE 2 (runner) - registers the runner against a repository or an
#   organization (auto-detected from RUNNER_URL), starts it, and de-registers it
#   when the container stops. Job processes never run as root.
#
# Required env:
#   RUNNER_URL                 Scope URL, auto-detected:
#                              * `https://github.com/<owner>`         -> organization
#                              * `https://github.com/<owner>/<repo>`  -> repository
#   and one of:
#   RUNNER_TOKEN               A registration token (~1h validity).
#   ACCESS_TOKEN               A GitHub token that may manage self-hosted runners
#                              for that scope. The entrypoint then mints the
#                              registration token at start (also retrying once
#                              if `config.sh` rejects a supplied one) and a
#                              removal token at stop.
#
# Optional env:
#   RUNNER_NAME    Runner name shown in the GitHub UI (default: container host).
#   RUNNER_LABELS  Comma-separated extra labels (default: kadenz-ci). The runner
#                  always applies self-hosted,Linux,X64 itself.
#   RUNNER_GROUP   Runner group (default: Default).
#   RUNNER_WORKDIR Work directory (default: _work).
#   EPHEMERAL      When "true", register with --ephemeral: the runner takes one
#                  job and de-registers itself. Default: false.
#   RUNNER_GRACEFUL_STOP_TIMEOUT
#                  Seconds to wait for the runner listener to shut down before
#                  de-registering on container stop (default: 5). Keep it below
#                  the container runtime's stop grace period.
#   DOCKER_SOCK_SYNTHETIC_GID
#                  GID of the `dockerhost` group used when the mounted Docker
#                  socket is owned by gid 0 (default: 2375).
#
# Token handling: neither token is passed on a command line, and the runner and
# its jobs are started from a process whose environment does not contain them.
#
# Test hook:
#   KADENZ_CI_ENTRYPOINT_SOURCE_ONLY   Internal. When "1" the script only
#                                      defines its helper functions, for
#                                      tests/smoke.sh. Never set it otherwise.

set -euo pipefail

# Name of the unprivileged runner user. Baked into the image as an ENV by the
# Dockerfile; default kept here so the script is runnable in isolation.
RUNNER_USER="${RUNNER_USER:-runner}"
DOCKER_SOCK="${DOCKER_SOCK:-/var/run/docker.sock}"

# ============================================================================
# Pure helpers (also exercised directly by tests/smoke.sh)
# ============================================================================

# parse_runner_scope <url>
#
# Parse RUNNER_URL into scope kind + owner (+ repo, for repo-scoped). Sets
# globals _SCOPE_KIND (`org` or `repo`), _SCOPE_OWNER, _SCOPE_REPO (empty
# string for org-scoped). Returns 0 on match, 1 on anything else — caller
# decides how to surface the failure so we can format the error message with
# the actual bad URL.
#
# Accepts a trailing slash. Owner/repo character class matches GitHub's own
# permitted set (alnum plus `.`, `_`, `-`).
parse_runner_scope() {
  local url="${1:-}"
  url="${url%/}"
  if [[ "${url}" =~ ^https://github\.com/([A-Za-z0-9._-]+)$ ]]; then
    _SCOPE_KIND="org"
    _SCOPE_OWNER="${BASH_REMATCH[1]}"
    _SCOPE_REPO=""
    return 0
  fi
  if [[ "${url}" =~ ^https://github\.com/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)$ ]]; then
    _SCOPE_KIND="repo"
    _SCOPE_OWNER="${BASH_REMATCH[1]}"
    _SCOPE_REPO="${BASH_REMATCH[2]}"
    return 0
  fi
  return 1
}

# scope_endpoint <registration|remove>
#
# Print the correct GitHub REST endpoint URL for the current scope + the
# requested token operation. Requires parse_runner_scope to have been called
# first (reads _SCOPE_KIND / _SCOPE_OWNER / _SCOPE_REPO). Verified against
# docs.github.com/rest/actions/self-hosted-runners:
#
#   org-scoped   POST /orgs/{org}/actions/runners/(registration|remove)-token
#   repo-scoped  POST /repos/{owner}/{repo}/actions/runners/(registration|remove)-token
scope_endpoint() {
  local op="${1:?scope_endpoint: operation required}"
  case "${op}" in
    registration|remove) ;;
    *) echo "scope_endpoint: unknown op '${op}'" >&2; return 2 ;;
  esac
  case "${_SCOPE_KIND:-}" in
    org)
      printf 'https://api.github.com/orgs/%s/actions/runners/%s-token\n' \
        "${_SCOPE_OWNER}" "${op}"
      ;;
    repo)
      printf 'https://api.github.com/repos/%s/%s/actions/runners/%s-token\n' \
        "${_SCOPE_OWNER}" "${_SCOPE_REPO}" "${op}"
      ;;
    *)
      echo "scope_endpoint: scope not initialized (call parse_runner_scope first)" >&2
      return 2
      ;;
  esac
}

# mint_token <registration|remove>
#
# Mint a registration or removal token via the GitHub REST API. Reads
# _ACCESS_TOKEN from the caller's scope and prints the new token on stdout,
# nothing on failure. The Authorization header goes to curl on stdin (printf is
# a shell builtin), so the token never shows up in the process list. `-q`: no
# curl settings from the home folder, which earlier jobs could write to.
#
# shellcheck disable=SC2329  # invoked directly and indirectly (from cleanup)
mint_token() {
  local op="${1:?mint_token: operation required}" endpoint
  endpoint="$(scope_endpoint "${op}")" || return 1
  printf 'Authorization: Bearer %s\n' "${_ACCESS_TOKEN}" \
    | curl -q -fsS --max-time 20 -X POST \
      -H @- \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      "${endpoint}" \
    | jq -r '.token // empty'
}

# ============================================================================
# Test-mode short-circuit
# ============================================================================
# Sourced by tests/smoke.sh so the harness can call the helpers above without
# executing PHASE 1 or PHASE 2. `return` works only when sourced; when the
# script is exec'd normally this variable is unset and the guard is a no-op.
if [[ "${KADENZ_CI_ENTRYPOINT_SOURCE_ONLY:-0}" == "1" ]]; then
  # `return` works when this file is sourced by tests/smoke.sh; if the guard
  # was ever hit in an exec'd container we still want to bail rather than
  # continue into PHASE 1.
  # shellcheck disable=SC2317  # unreachable ONLY when sourced; reachable when exec'd
  { return 0 2>/dev/null || exit 0; }
fi

# --- PHASE 1: root-only socket-GID grant, then drop to the runner user ------
# `id -u` == 0 means we are still in the brief root phase. After the gosu
# re-exec below we come back in as `runner` and skip straight to PHASE 2.
if [[ "$(id -u)" -eq 0 ]]; then
  if [[ -S "${DOCKER_SOCK}" ]]; then
    # Host GID that owns the bind-mounted socket. The runner must be a member
    # of a group with THIS gid to pass the kernel's group permission check on
    # the socket (mode 0660, group rw).
    SOCK_GID="$(stat -c '%g' "${DOCKER_SOCK}")"

    if [[ "${SOCK_GID}" -eq 0 ]]; then
      # GID-0 edge case: the socket is owned by group root
      # (root:root 0660 — a common Docker-host default). Adding `runner` to gid 0
      # would grant it group-level access to EVERY group-0-writable path in
      # the image, far beyond the socket. Instead, re-group the socket onto a
      # dedicated synthetic gid and grant membership in that group only.
      #
      # Note: chgrp on a bind-mounted socket changes the group on the host
      # inode as well (the host daemon re-creates the socket with its own
      # ownership on restart). If the mount is read-only or the chgrp fails
      # for any other reason, we fail CLOSED: no grant is made, and jobs that
      # need Docker fail loudly at job time instead of the runner user
      # silently joining group root.
      SYNTHETIC_GID="${DOCKER_SOCK_SYNTHETIC_GID:-2375}"
      echo "WARNING: ${DOCKER_SOCK} is owned by gid 0 (root). Re-grouping it to a dedicated group (gid ${SYNTHETIC_GID}) instead of adding '${RUNNER_USER}' to the root group." >&2
      if ! getent group "${SYNTHETIC_GID}" >/dev/null 2>&1; then
        groupadd -g "${SYNTHETIC_GID}" dockerhost
      fi
      SOCK_GROUP_NAME="$(getent group "${SYNTHETIC_GID}" | cut -d: -f1)"
      if chgrp "${SOCK_GROUP_NAME}" "${DOCKER_SOCK}"; then
        usermod -aG "${SOCK_GROUP_NAME}" "${RUNNER_USER}"
        echo "Granted '${RUNNER_USER}' access to ${DOCKER_SOCK} via group '${SOCK_GROUP_NAME}' (gid ${SYNTHETIC_GID})."
      else
        echo "WARNING: could not re-group ${DOCKER_SOCK} (read-only mount?). Skipping the docker grant entirely — '${RUNNER_USER}' will NOT be added to group root. Jobs that need Docker will fail at job time." >&2
      fi
    else
      # Reuse an existing group with that GID if the base image already has
      # one (e.g. the gid collides with `users`); otherwise create a synthetic
      # `dockerhost` group. Either way we then add `runner` to whatever group
      # name carries that GID.
      if ! getent group "${SOCK_GID}" >/dev/null 2>&1; then
        groupadd -g "${SOCK_GID}" dockerhost
      fi
      SOCK_GROUP_NAME="$(getent group "${SOCK_GID}" | cut -d: -f1)"

      usermod -aG "${SOCK_GROUP_NAME}" "${RUNNER_USER}"
      echo "Granted '${RUNNER_USER}' access to ${DOCKER_SOCK} via group '${SOCK_GROUP_NAME}' (gid ${SOCK_GID})."
    fi
  else
    # No socket mounted. This is the default: jobs that need Docker fail at
    # job time, everything else runs.
    echo "No Docker socket at ${DOCKER_SOCK}; jobs cannot use Docker."
  fi

  # Hand off to the unprivileged runner. `exec gosu` replaces this root process
  # with the runner-owned re-exec of THIS script, so:
  #   * the runner job process is never root (no RUNNER_ALLOW_RUNASROOT), and
  #   * docker's SIGTERM/SIGINT on `docker stop` reaches the runner phase, so
  #     the de-register trap below still fires.
  # `--` ends gosu's option parsing; "$0" "$@" re-runs this script as `runner`.
  exec gosu "${RUNNER_USER}" "$0" "$@"
fi

# --- PHASE 2: runner-user registration + run --------------------------------

# --- token hygiene ------------------------------------------------------------
# `unset` alone is not enough: /proc/<pid>/environ keeps the environment a
# process was started with, and job steps run as the same user as this script.
# So the script re-executes itself once without the two variables and hands the
# values over on file descriptor 3, which is closed before anything else runs.
if [[ -z "${ENTRYPOINT_TOKENS_ON_FD3:-}" ]]; then
  _reg="${RUNNER_TOKEN:-}"
  _pat="${ACCESS_TOKEN:-}"
  exec env -u RUNNER_TOKEN -u ACCESS_TOKEN ENTRYPOINT_TOKENS_ON_FD3=1 \
    "${BASH}" "$0" "$@" 3<<<"${_reg//[$'\r\n']/}"$'\n'"${_pat//[$'\r\n']/}"
fi
unset ENTRYPOINT_TOKENS_ON_FD3 RUNNER_TOKEN ACCESS_TOKEN
_REG_TOKEN=""
_ACCESS_TOKEN=""
{
  IFS= read -r _REG_TOKEN || true
  IFS= read -r _ACCESS_TOKEN || true
} <&3
exec 3<&-

RUNNER_URL="${RUNNER_URL:-}"
RUNNER_NAME="${RUNNER_NAME:-$(hostname)}"
RUNNER_LABELS="${RUNNER_LABELS:-kadenz-ci}"
RUNNER_GROUP="${RUNNER_GROUP:-Default}"
RUNNER_WORKDIR="${RUNNER_WORKDIR:-_work}"
EPHEMERAL="${EPHEMERAL:-false}"
RUNNER_GRACEFUL_STOP_TIMEOUT="${RUNNER_GRACEFUL_STOP_TIMEOUT:-5}"
[[ "${RUNNER_GRACEFUL_STOP_TIMEOUT}" =~ ^[0-9]+$ ]] || RUNNER_GRACEFUL_STOP_TIMEOUT=5

# --- scope detection --------------------------------------------------------
# Fail before touching any token if RUNNER_URL is neither org nor repo. There is
# no default: the operator has to say where the runner belongs.
if ! parse_runner_scope "${RUNNER_URL}"; then
  echo "::error::RUNNER_URL '${RUNNER_URL}' does not match either supported shape." >&2
  echo "::error::  org-scoped:  https://github.com/<owner>" >&2
  echo "::error::  repo-scoped: https://github.com/<owner>/<repo>" >&2
  echo "::error::See https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners" >&2
  exit 1
fi
# shellcheck disable=SC2016  # inner ${_SCOPE_REPO} inside :+ IS expanded by bash
echo "Detected runner scope: ${_SCOPE_KIND} (owner='${_SCOPE_OWNER}'${_SCOPE_REPO:+, repo='${_SCOPE_REPO}'})"

# RUNNER_HOME is baked as an ENV by the Dockerfile (/home/runner). Prefer it
# over $HOME so we don't depend on gosu/libcontainer having reset $HOME to the
# target user's passwd home during the privilege drop.
cd "${RUNNER_HOME:-${HOME}}/actions-runner"

# --- configuration left over from an earlier start ----------------------------
# A container that is restarted (not recreated) keeps its filesystem. If the
# de-registration did not complete, config.sh would refuse to configure again.
# With ACCESS_TOKEN we drop the local files and register afresh (--replace takes
# over the name); without it the existing registration is the only one we have.
REUSE_REGISTRATION="false"
if [[ -f .runner ]]; then
  if [[ -n "${_ACCESS_TOKEN}" ]]; then
    echo "Found the configuration of an earlier start; registering again."
    rm -f .runner .runner_migrated .credentials .credentials_migrated .credentials_rsaparams
  else
    echo "Found the configuration of an earlier start and no ACCESS_TOKEN; reusing it."
    REUSE_REGISTRATION="true"
  fi
fi

# --- registration-token acquisition ------------------------------------------
if [[ "${REUSE_REGISTRATION}" != "true" && -z "${_REG_TOKEN}" ]]; then
  if [[ -z "${_ACCESS_TOKEN}" ]]; then
    echo "::error::Neither RUNNER_TOKEN nor ACCESS_TOKEN is set." >&2
    echo "::error::Provide RUNNER_TOKEN (registration token, ~1h validity) or ACCESS_TOKEN (may manage self-hosted runners for this ${_SCOPE_KIND})." >&2
    exit 1
  fi
  echo "RUNNER_TOKEN is empty — minting a fresh ${_SCOPE_KIND}-scoped registration token via the GitHub API..."
  _REG_TOKEN="$(mint_token registration || true)"
  if [[ -z "${_REG_TOKEN}" ]]; then
    echo "::error::Auto-mint failed. Verify that ACCESS_TOKEN may manage self-hosted runners, that the ${_SCOPE_KIND} '${_SCOPE_OWNER}${_SCOPE_REPO:+/${_SCOPE_REPO}}' exists, and that api.github.com is reachable." >&2
    exit 1
  fi
fi

# --- graceful stop + de-registration ------------------------------------------
# Covers SIGTERM/SIGINT (docker stop / compose down) through the signal trap and
# every other script exit through the EXIT trap, guarded so it runs only once.
#
# The listener is stopped first, then the runner is de-registered. Registration
# tokens expire after about an hour, so with ACCESS_TOKEN a fresh removal token
# is minted here; without it the registration token is tried, and past the first
# hour the runner stays listed as offline until --replace (same RUNNER_NAME) or
# a manual removal.
RUNNER_PID=""
CLEANUP_DONE="false"

# shellcheck disable=SC2329  # invoked indirectly (from cleanup, itself trap-invoked)
fetch_removal_token() {
  # Thin wrapper preserved for readability at the call site; the scope-aware
  # logic lives in mint_token / scope_endpoint above.
  mint_token remove
}

# shellcheck disable=SC2329  # invoked via the EXIT trap and on_stop_signal
cleanup() {
  # Idempotency guard: reachable from both the signal trap and the EXIT trap.
  [[ "${CLEANUP_DONE}" == "true" ]] && return 0
  CLEANUP_DONE="true"

  # (1) Stop the listener first, bounded. run.sh only forwards signals when
  # RUNNER_MANUALLY_TRAP_SIG is set (see where run.sh is started below).
  if [[ -n "${RUNNER_PID}" ]] && kill -0 "${RUNNER_PID}" 2>/dev/null; then
    echo "Stopping runner listener (pid ${RUNNER_PID}, timeout ${RUNNER_GRACEFUL_STOP_TIMEOUT}s)..."
    kill -TERM "${RUNNER_PID}" 2>/dev/null || true
    local waited=0
    while kill -0 "${RUNNER_PID}" 2>/dev/null \
        && [[ "${waited}" -lt "${RUNNER_GRACEFUL_STOP_TIMEOUT}" ]]; do
      sleep 1
      waited=$((waited + 1))
    done
    if kill -0 "${RUNNER_PID}" 2>/dev/null; then
      echo "Runner listener still up after ${RUNNER_GRACEFUL_STOP_TIMEOUT}s — proceeding to de-register; it will be torn down with the container." >&2
    fi
  fi

  # (2) De-register with the freshest token available. Without a `.runner`
  # file nothing is configured (never registered, or an ephemeral runner that
  # already removed itself).
  [[ -f .runner ]] || return 0
  local remove_token=""
  if [[ -n "${_ACCESS_TOKEN}" ]]; then
    echo "Minting a fresh ${_SCOPE_KIND}-scoped removal token via the GitHub API..."
    remove_token="$(fetch_removal_token || true)"
    [[ -z "${remove_token}" ]] && \
      echo "Could not mint a removal token (ACCESS_TOKEN lacks the permission, or API unreachable) — falling back to the registration token." >&2
  fi
  if [[ -z "${remove_token}" ]]; then
    remove_token="${_REG_TOKEN}"
  fi
  if [[ -z "${remove_token}" ]]; then
    echo "No token to de-register with; remove the runner manually if it lingers." >&2
    return 0
  fi

  echo "De-registering runner '${RUNNER_NAME}'..."
  # The token goes in through the environment of this one command
  # (ACTIONS_RUNNER_INPUT_*, read and masked by the runner), not as an argument.
  ACTIONS_RUNNER_INPUT_TOKEN="${remove_token}" ./config.sh remove || \
    echo "De-registration failed (token expired or already removed); remove manually if it lingers." >&2
}

# shellcheck disable=SC2329  # invoked via the SIGINT/SIGTERM trap
on_stop_signal() {
  # Reset the signal traps so a repeated signal during cleanup cannot
  # re-enter the handler; the EXIT trap still runs but cleanup() is guarded.
  trap - SIGINT SIGTERM
  echo "Caught stop signal."
  cleanup
  exit 0
}
trap on_stop_signal SIGINT SIGTERM
trap cleanup EXIT

# --- (re)register --------------------------------------------------------
# --replace re-uses the name if a stale registration exists. --unattended
# avoids interactive prompts. --disableupdate keeps the runner version pinned
# to the baked binary; GitHub stops assigning jobs to a runner that stays
# outdated for too long, so pull newer images regularly.
build_config_args() {
  CONFIG_ARGS=(
    --url "${RUNNER_URL}"
    --name "${RUNNER_NAME}"
    --labels "${RUNNER_LABELS}"
    --runnergroup "${RUNNER_GROUP}"
    --work "${RUNNER_WORKDIR}"
    --unattended
    --replace
    --disableupdate
  )
  if [[ "${EPHEMERAL}" == "true" ]]; then
    CONFIG_ARGS+=(--ephemeral)
  fi
}

# The registration token is passed like the removal token above: in the
# environment of this command only, never as an argument.
configure_runner() {
  ACTIONS_RUNNER_INPUT_TOKEN="${_REG_TOKEN}" ./config.sh "${CONFIG_ARGS[@]}"
}

register_runner() {
  build_config_args
  echo "Registering runner '${RUNNER_NAME}' (labels: ${RUNNER_LABELS}) against ${RUNNER_URL}"
  if configure_runner; then
    return 0
  fi
  # config.sh refused, for example because the supplied RUNNER_TOKEN expired.
  # With ACCESS_TOKEN, mint a fresh registration token and retry once.
  if [[ -z "${_ACCESS_TOKEN}" ]]; then
    echo "::error::config.sh failed and ACCESS_TOKEN is not set — cannot auto-recover. Provide a fresh RUNNER_TOKEN or ACCESS_TOKEN." >&2
    exit 1
  fi
  echo "config.sh refused the supplied registration token. Minting a fresh ${_SCOPE_KIND}-scoped token and retrying once..."
  _REG_TOKEN="$(mint_token registration || true)"
  if [[ -z "${_REG_TOKEN}" ]]; then
    echo "::error::Fresh registration-token mint failed on retry — giving up." >&2
    exit 1
  fi
  configure_runner
}

if [[ "${REUSE_REGISTRATION}" != "true" ]]; then
  register_runner
fi

# run.sh in the background + `wait` so the traps can fire on signal.
# RUNNER_MANUALLY_TRAP_SIG makes run.sh run the listener in the background
# and forward SIGINT/SIGTERM to it (upstream actions/runner
# src/Misc/layoutroot/run.sh, runWithManualTrap: `trap 'kill -INT -$PID' INT
# TERM`) — without it, run.sh ignores our TERM in cleanup() and the listener
# would only die with the container teardown.
# Job control around the start: without it bash starts a background process with
# SIGINT ignored, every process below inherits that, and the forwarded SIGINT
# does nothing (#43).
set -m
RUNNER_MANUALLY_TRAP_SIG=1 ./run.sh &
RUNNER_PID=$!
set +m

RUNNER_EXIT=0
wait "${RUNNER_PID}" || RUNNER_EXIT=$?

if [[ "${EPHEMERAL}" == "true" && "${RUNNER_EXIT}" -eq 0 ]]; then
  # An ephemeral runner de-registers itself after its single job — a remove
  # call would only produce a spurious failure message. Skip cleanup.
  CLEANUP_DONE="true"
fi

# Falling off the end (run.sh finished or crashed) still de-registers via the
# EXIT trap; the runner's own exit code is preserved as the container's.
exit "${RUNNER_EXIT}"
