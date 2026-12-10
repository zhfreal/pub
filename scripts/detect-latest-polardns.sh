#!/usr/bin/env bash
# ==============================================================================
# PolarDNS Latest Stable & Pre-Release Detector
#
# Queries GitHub Releases for zhfreal/polardns and returns the highest stable
# and prerelease tags ordered via Debian version comparison (`~` prereleases).
# ==============================================================================
set -euo pipefail

REPO="zhfreal/polardns"
FORMAT="env"  # env | json

show_help() {
    cat <<EOF
PolarDNS Latest Release Detector

Usage: $(basename "$0") [OPTIONS]

Options:
  --repo <owner/name>   GitHub repository (default: ${REPO})
  --format <fmt>        Output format: env or json (default: ${FORMAT})
  -h, --help            Show this help message
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --repo)
            REPO="$2"
            shift 2
            ;;
        --repo=*)
            REPO="${1#*=}"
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
    env|json) ;;
    *)
        echo "Error: Invalid --format '${FORMAT}' (expected env or json)" >&2
        exit 1
        ;;
esac

python3 - "${REPO}" "${FORMAT}" <<'PY'
import functools
import json
import os
import subprocess
import sys
import time
import urllib.request

repo = sys.argv[1]
fmt = sys.argv[2]

url = f"https://api.github.com/repos/{repo}/releases?per_page=30"
headers = {"Accept": "application/vnd.github+json", "User-Agent": "zhfreal-pub-detector"}
token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or ""
if token:
    headers["Authorization"] = f"Bearer {token}"

data = None
last_err = None
for i in range(4):
    try:
        req = urllib.request.Request(url, headers=headers)
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.load(resp)
        break
    except Exception as exc:
        last_err = exc
        time.sleep(2 * (i + 1))

if data is None:
    raise SystemExit(f"Failed to query GitHub releases for {repo}: {last_err}")

def to_deb_ver(tag):
    raw = tag[1:] if tag.startswith("v") else tag
    if "-" in raw:
        return raw.replace("-", "~", 1)
    return raw

def cmp_items(a, b):
    va, vb = a["deb_version"], b["deb_version"]
    if va == vb:
        return 0
    rc = subprocess.run(["dpkg", "--compare-versions", va, "gt", vb]).returncode
    return -1 if rc == 0 else 1

stable = []
testing = []
for rel in data:
    if rel.get("draft"):
        continue
    tag = rel.get("tag_name", "")
    if not tag:
        continue
    item = {
        "tag": tag,
        "version": tag[1:] if tag.startswith("v") else tag,
        "deb_version": to_deb_ver(tag),
        "prerelease": bool(rel.get("prerelease")),
    }
    if item["prerelease"] or "-" in item["version"]:
        testing.append(item)
    else:
        stable.append(item)

stable.sort(key=functools.cmp_to_key(cmp_items))
testing.sort(key=functools.cmp_to_key(cmp_items))

best_stable = stable[0] if stable else {"tag": "", "version": "", "deb_version": ""}
best_testing = testing[0] if testing else {"tag": "", "version": "", "deb_version": ""}

out = {
    "STABLE_TAG": best_stable["tag"],
    "STABLE_VERSION": best_stable["version"],
    "STABLE_DEB_VERSION": best_stable["deb_version"],
    "TESTING_TAG": best_testing["tag"],
    "TESTING_VERSION": best_testing["version"],
    "TESTING_DEB_VERSION": best_testing["deb_version"],
}

if fmt == "json":
    print(json.dumps(out, indent=2))
else:
    for k, v in out.items():
        print(f"{k}={v}")
PY
