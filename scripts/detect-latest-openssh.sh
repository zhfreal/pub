#!/usr/bin/env bash
# ==============================================================================
# Launchpad Latest OpenSSH Source Version Detector
#
# Queries Ubuntu's Launchpad primary archive API for Published openssh source
# packages and selects the highest Debian version via `dpkg --compare-versions`.
# ==============================================================================
set -euo pipefail

POCKETS="Release,Updates,Security,Proposed"
FORMAT="env"  # env | json | version

show_help() {
    cat <<EOF
Launchpad Latest OpenSSH Source Version Detector

Usage: $(basename "$0") [OPTIONS]

Options:
  --pockets <list>    Comma-separated pockets to consider (default: ${POCKETS})
  --format <fmt>      Output format: env, json, or version (default: ${FORMAT})
  -h, --help          Show this help message
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --pockets)
            POCKETS="$2"
            shift 2
            ;;
        --pockets=*)
            POCKETS="${1#*=}"
            shift
            ;;
        --format)
            FORMAT="$2"
            shift 2
            ;;
        --format=*)
            FORMAT="${1#*=}"
            shift
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            exit 1
            ;;
    esac
done

case "${FORMAT}" in
    env|json|version) ;;
    *)
        echo "Error: Invalid --format '${FORMAT}' (expected env, json, or version)" >&2
        exit 1
        ;;
esac

if ! command -v python3 >/dev/null 2>&1 || ! command -v dpkg >/dev/null 2>&1; then
    echo "Error: python3 and dpkg are required." >&2
    exit 1
fi

python3 - "${POCKETS}" "${FORMAT}" <<'PY'
import functools
import json
import subprocess
import sys
import time
import urllib.request

allowed_pockets = {p.strip() for p in sys.argv[1].split(",") if p.strip()}
fmt = sys.argv[2]

api = (
    "https://api.launchpad.net/devel/ubuntu/+archive/primary"
    "?ws.op=getPublishedSources&exact_match=true"
    "&source_name=openssh&status=Published&ws.size=50"
)

data = None
last_err = None
for i in range(4):
    try:
        with urllib.request.urlopen(api, timeout=45) as resp:
            data = json.load(resp)
        break
    except Exception as exc:
        last_err = exc
        time.sleep(2 * (i + 1))

if data is None:
    raise SystemExit(f"Failed to query Launchpad API: {last_err}")

candidates = []
for entry in data.get("entries", []):
    if entry.get("status") != "Published":
        continue
    pocket = entry.get("pocket", "")
    if allowed_pockets and pocket not in allowed_pockets:
        continue
    ver = entry.get("source_package_version", "")
    if not ver:
        continue
    series = entry.get("distro_series_link", "").rstrip("/").split("/")[-1]
    candidates.append({
        "version": ver,
        "series": series,
        "pocket": pocket,
        "date_published": entry.get("date_published", ""),
    })

if not candidates:
    raise SystemExit(f"No Published openssh entries found for pockets={sorted(allowed_pockets)}")

def cmp_entries(a, b):
    va = a["version"]
    vb = b["version"]
    if va == vb:
        return 0
    rc = subprocess.run(["dpkg", "--compare-versions", va, "gt", vb]).returncode
    return -1 if rc == 0 else 1

candidates.sort(key=functools.cmp_to_key(cmp_entries))
best = candidates[0]

source_version = best["version"]
no_epoch = source_version.split(":", 1)[-1]
upstream_version = no_epoch.split("-", 1)[0]
expected_upstream = f"OpenSSH_{upstream_version}"

result = {
    "SOURCE_VERSION": source_version,
    "NO_EPOCH_VERSION": no_epoch,
    "UPSTREAM_VERSION": upstream_version,
    "EXPECTED_UPSTREAM": expected_upstream,
    "SERIES": best["series"],
    "POCKET": best["pocket"],
}

if fmt == "version":
    print(source_version)
elif fmt == "json":
    print(json.dumps(result, indent=2))
else:
    for k, v in result.items():
        print(f"{k}={v}")
PY
