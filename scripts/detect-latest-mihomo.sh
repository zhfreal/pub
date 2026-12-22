#!/usr/bin/env bash
# ==============================================================================
# Mihomo Latest Tag Detector (zhfreal/mihomo)
#
# Queries tags via `git ls-remote --tags --refs` (respecting GIT_SSH_COMMAND
# for private repositories) and picks the highest version via `dpkg --compare-versions`.
# ==============================================================================
set -euo pipefail

REPO="git@github.com:zhfreal/mihomo.git"
FORMAT="env"  # env | json | tag

show_help() {
    cat <<EOF
Mihomo Latest Tag Detector

Usage: $(basename "$0") [OPTIONS]

Options:
  --repo <git-url>   Git repository URL or local path (default: ${REPO})
  --format <fmt>     Output format: env, json, or tag (default: ${FORMAT})
  -h, --help         Show this help message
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
    env|json|tag) ;;
    *)
        echo "Error: Invalid --format '${FORMAT}' (expected env, json, or tag)" >&2
        exit 1
        ;;
esac

if ! command -v git >/dev/null 2>&1 || ! command -v dpkg >/dev/null 2>&1; then
    echo "Error: git and dpkg are required." >&2
    exit 1
fi

LS_REMOTE_OUT="$(git ls-remote --tags --refs "${REPO}")"

python3 - "${FORMAT}" "${LS_REMOTE_OUT}" <<'PY'
import functools
import json
import re
import subprocess
import sys

fmt = sys.argv[1]
raw = sys.argv[2]

tag_re = re.compile(r"^v\d+\.\d+\.\d+(?:[+-].+)?$")
by_commit = {}

for line in raw.splitlines():
    parts = line.strip().split()
    if len(parts) != 2:
        continue
    sha, ref = parts
    if not ref.startswith("refs/tags/"):
        continue
    tag = ref[len("refs/tags/"):]
    if not tag_re.match(tag):
        continue
    # Skip prerelease alpha/beta tags if any exist alongside stable tags
    if re.search(r"-(?:alpha|beta|rc)", tag, re.IGNORECASE):
        continue
    # Prefer +patch tags over -patch tags on the same commit
    prev = by_commit.get(sha)
    if prev is None:
        by_commit[sha] = tag
    elif "+" in tag and "+" not in prev:
        by_commit[sha] = tag

if not by_commit:
    raise SystemExit("No matching Mihomo v* tags found.")

def norm_cmp_ver(tag):
    v = tag[1:] if tag.startswith("v") else tag
    # Normalize -patchN -> +patchN for comparison
    v = re.sub(r"-patch(\d+)", r"+patch\1", v)
    return v

def cmp_items(a, b):
    va, vb = a["cmp_ver"], b["cmp_ver"]
    if va == vb:
        # Prefer +patch over -patch if identical normalized version
        if "+" in a["tag"] and "+" not in b["tag"]:
            return -1
        if "+" in b["tag"] and "+" not in a["tag"]:
            return 1
        return 0
    rc = subprocess.run(["dpkg", "--compare-versions", va, "gt", vb]).returncode
    return -1 if rc == 0 else 1

items = []
for sha, tag in by_commit.items():
    items.append({
        "tag": tag,
        "commit": sha[:8],
        "cmp_ver": norm_cmp_ver(tag),
    })

items.sort(key=functools.cmp_to_key(cmp_items))
best = items[0]

tag = best["tag"]
deb_ver = tag[1:] if tag.startswith("v") else tag
deb_ver = re.sub(r"-patch(\d+)", r"+patch\1", deb_ver)
release_tag = f"mihomo-{tag}"

out = {
    "MIHOMO_TAG": tag,
    "MIHOMO_COMMIT": best["commit"],
    "MIHOMO_DEB_VERSION": deb_ver,
    "MIHOMO_RELEASE_TAG": release_tag,
}

if fmt == "tag":
    print(tag)
elif fmt == "json":
    print(json.dumps(out, indent=2))
else:
    for k, v in out.items():
        print(f"{k}={v}")
PY
