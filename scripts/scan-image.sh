#!/usr/bin/env bash
#
# Vulnerability scan of an image in the local Docker daemon, with the Trivy
# binary that is pinned (version and SHA-256) inside that image.
#
# The result goes to the log and to the job summary. The script fails only for
# CRITICAL findings that have a fixed version. There is deliberately no ignore
# list: such a finding is repaired by updating.
#
# Usage: bash scripts/scan-image.sh <image>

set -euo pipefail

image="${1:?usage: scan-image.sh <image>}"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
work="$(mktemp -d)"
report="${work}/report.json"

# Take the binary out of the image and run it on the host, so the scanner needs
# no access to the Docker socket from inside a container.
container="$(docker create "${image}")"
docker cp "${container}:/usr/local/bin/trivy" "${work}/trivy"
docker rm "${container}" >/dev/null

"${work}/trivy" image --scanners vuln --timeout 15m \
  --format json --output "${report}" "${image}"

# A scan that recognised no operating system has not checked the image.
jq -e '.Metadata.OS.Family and (.Results | length > 0)' "${report}" >/dev/null || {
  echo "::error::Trivy did not recognise the image; treating the scan as failed."
  exit 1
}

# One record per finding, with "" as the fixed version if there is none.
# shellcheck disable=SC2016  # $target is a jq variable, not a shell variable
findings='[.Results[] | .Target as $target | .Vulnerabilities[]?
  | {severity: .Severity, id: .VulnerabilityID, package: .PkgName,
     installed: .InstalledVersion, fixed: (.FixedVersion // ""),
     where: (.PkgPath // $target)}]'

{
  echo "## Vulnerability scan of the image"
  echo
  "${work}/trivy" --version | sed -n '1s/^Version: /Trivy /p'
  echo
  echo "| Severity | Findings | With a fix |"
  echo "| --- | --- | --- |"
  jq -r "${findings}"' as $all
    | ["CRITICAL", "HIGH", "MEDIUM", "LOW", "UNKNOWN"][] as $s
    | [$all[] | select(.severity == $s)] as $f
    | "| \($s) | \($f | length) | \([$f[] | select(.fixed != "")] | length) |"' "${report}"
  echo
  echo "### CRITICAL, and HIGH with a fix"
  echo
  echo "| Severity | ID | Package | Installed | Fixed in | Where |"
  echo "| --- | --- | --- | --- | --- | --- |"
  jq -r "${findings}"'
    | map(select(.severity == "CRITICAL" or (.severity == "HIGH" and .fixed != "")))
    | sort_by(.severity, .where, .id)[]
    | "| \(.severity) | \(.id) | \(.package) | \(.installed) | \(.fixed) | \(.where) |"' "${report}"
} | tee -a "${summary}"

blocking="$(jq "${findings}"' | map(select(.severity == "CRITICAL" and .fixed != "")) | length' "${report}")"
if [[ "${blocking}" -gt 0 ]]; then
  echo "::error::${blocking} CRITICAL finding(s) with a fix. Update the affected component."
  exit 1
fi
echo "No CRITICAL finding with a fix."
