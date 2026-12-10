#!/usr/bin/env bash
# ==============================================================================
# OpenSSH Backport .deb Builder for Ubuntu 26.04 (resolute)
#
# Fetches official Ubuntu Launchpad source packages from:
#   https://launchpad.net/ubuntu/+source/openssh/
# verifies SHA256 checksums from the .dsc, installs build dependencies inside
# an Ubuntu 26.04 container, builds binary .deb packages as an unprivileged user
# (including OpenSSH's unit and compat tests), and exports *.deb files.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

SOURCE_PACKAGE="openssh"
SOURCE_VERSION="1:10.6p2-1ubuntu2"
BACKPORT_SUFFIX="~26.04.1"
DIST="resolute"
UBUNTU_IMAGE="ubuntu:26.04"
OUT_DIR="${REPO_ROOT}/dist"
WORK_DIR=""
IN_CONTAINER=false

show_help() {
    cat <<EOF
OpenSSH Ubuntu 26.04 (.deb) Backport Builder

Usage: $(basename "$0") [OPTIONS]

Options:
  --version <ver>           Launchpad source version (default: ${SOURCE_VERSION})
  --backport-suffix <suf>   Backport suffix appended to version (default: ${BACKPORT_SUFFIX})
  --dist <codename>         Target Ubuntu distribution codename (default: ${DIST})
  --image <docker-image>    Container image for host mode (default: ${UBUNTU_IMAGE})
  --out-dir <dir>           Output directory for built .deb files (default: ${OUT_DIR})
  --work-dir <dir>          Working directory inside container (default: temp dir)
  --in-container            Run build directly in current environment (Ubuntu 26.04)
  -h, --help                Show this help message
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --version)
            SOURCE_VERSION="$2"
            shift 2
            ;;
        --version=*)
            SOURCE_VERSION="${1#*=}"
            shift
            ;;
        --backport-suffix)
            BACKPORT_SUFFIX="$2"
            shift 2
            ;;
        --backport-suffix=*)
            BACKPORT_SUFFIX="${1#*=}"
            shift
            ;;
        --dist)
            DIST="$2"
            shift 2
            ;;
        --dist=*)
            DIST="${1#*=}"
            shift
            ;;
        --image)
            UBUNTU_IMAGE="$2"
            shift 2
            ;;
        --image=*)
            UBUNTU_IMAGE="${1#*=}"
            shift
            ;;
        --out-dir)
            OUT_DIR="$2"
            shift 2
            ;;
        --out-dir=*)
            OUT_DIR="${1#*=}"
            shift
            ;;
        --work-dir)
            WORK_DIR="$2"
            shift 2
            ;;
        --work-dir=*)
            WORK_DIR="${1#*=}"
            shift
            ;;
        --in-container)
            IN_CONTAINER=true
            shift
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            exit 1
            ;;
    esac
done

mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"

if [ "${IN_CONTAINER}" = false ]; then
    if ! command -v docker >/dev/null 2>&1; then
        echo "Error: docker is required when running without --in-container." >&2
        exit 1
    fi

    echo "===> Launching Ubuntu 26.04 build container (${UBUNTU_IMAGE})"
    exec docker run --rm \
        -e HOST_UID="$(id -u)" \
        -e HOST_GID="$(id -g)" \
        -v "${REPO_ROOT}:/workspace:ro" \
        -v "${OUT_DIR}:/out" \
        "${UBUNTU_IMAGE}" \
        bash /workspace/scripts/build-openssh-deb.sh \
            --in-container \
            --version "${SOURCE_VERSION}" \
            --backport-suffix "${BACKPORT_SUFFIX}" \
            --dist "${DIST}" \
            --out-dir /out
fi

export DEBIAN_FRONTEND=noninteractive

# Ensure universe is enabled (needed for dh-runit)
if [ -f /etc/apt/sources.list.d/ubuntu.sources ]; then
    if ! grep -qE '^Components:.*universe' /etc/apt/sources.list.d/ubuntu.sources; then
        sed -i -E 's/^(Components:.*)$/\1 universe/' /etc/apt/sources.list.d/ubuntu.sources
    fi
fi

echo "===> Installing base packaging and download tools"
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    python3 \
    dpkg-dev \
    devscripts \
    debhelper \
    fakeroot \
    build-essential \
    xz-utils

TMP_WORK=""
cleanup() {
    if [ -n "${TMP_WORK}" ] && [ -d "${TMP_WORK}" ]; then
        rm -rf "${TMP_WORK}"
    fi
}
trap cleanup EXIT

if [ -z "${WORK_DIR}" ]; then
    TMP_WORK="$(mktemp -d /tmp/openssh-build.XXXXXX)"
    WORK_DIR="${TMP_WORK}"
else
    mkdir -p "${WORK_DIR}"
    WORK_DIR="$(cd "${WORK_DIR}" && pwd)"
fi
chmod 0755 "${WORK_DIR}"

SRC_DL_DIR="${WORK_DIR}/download"
mkdir -p "${SRC_DL_DIR}"

echo "===> Resolving Launchpad source files for ${SOURCE_PACKAGE} ${SOURCE_VERSION}"
mapfile -t SOURCE_URLS < <(
    python3 - "${SOURCE_PACKAGE}" "${SOURCE_VERSION}" <<'PY'
import json
import sys
import time
import urllib.parse
import urllib.request

pkg = sys.argv[1]
ver = sys.argv[2]

def fetch_json(url, attempts=4):
    last_err = None
    for i in range(attempts):
        try:
            with urllib.request.urlopen(url, timeout=45) as resp:
                return json.load(resp)
        except Exception as exc:
            last_err = exc
            time.sleep(2 * (i + 1))
    raise last_err

urls = []
try:
    api = (
        "https://api.launchpad.net/devel/ubuntu/+archive/primary"
        "?ws.op=getPublishedSources&exact_match=true"
        f"&source_name={urllib.parse.quote(pkg)}"
        f"&version={urllib.parse.quote(ver)}"
        "&ws.size=10"
    )
    data = fetch_json(api)
    entries = data.get("entries", [])
    if entries:
        pub_link = entries[0]["self_link"]
        urls = fetch_json(f"{pub_link}?ws.op=sourceFileUrls") or []
except Exception as exc:
    print(f"Launchpad API lookup failed ({exc}); falling back to direct sourcefiles URL", file=sys.stderr)

if not urls:
    no_epoch = ver.split(":", 1)[-1]
    base = f"https://launchpad.net/ubuntu/+archive/primary/+sourcefiles/{pkg}/{ver}"
    dsc_url = f"{base}/{pkg}_{no_epoch}.dsc"
    dsc_text = None
    for i in range(4):
        try:
            with urllib.request.urlopen(dsc_url, timeout=45) as resp:
                dsc_text = resp.read().decode("utf-8")
            break
        except Exception:
            time.sleep(2 * (i + 1))
    if not dsc_text:
        raise SystemExit(f"Failed to fetch {dsc_url}")
    urls = [dsc_url]
    in_sha256 = False
    for line in dsc_text.splitlines():
        if line.startswith("Checksums-Sha256:"):
            in_sha256 = True
            continue
        if in_sha256:
            if not line.startswith(" "):
                break
            parts = line.split()
            if len(parts) == 3:
                urls.append(f"{base}/{parts[2]}")

for u in urls:
    print(u)
PY
)

DSC_FILE=""
for url in "${SOURCE_URLS[@]}"; do
    fname="$(basename "${url}")"
    echo "Downloading ${url}"
    curl -fsSL --retry 5 --retry-delay 2 --retry-all-errors -o "${SRC_DL_DIR}/${fname}" "${url}"
    if [[ "${fname}" == *.dsc ]]; then
        DSC_FILE="${SRC_DL_DIR}/${fname}"
    fi
done

if [ -z "${DSC_FILE}" ] || [ ! -f "${DSC_FILE}" ]; then
    echo "Error: Failed to download .dsc file for ${SOURCE_PACKAGE} ${SOURCE_VERSION}" >&2
    exit 1
fi

echo "===> Verifying SHA256 checksums from $(basename "${DSC_FILE}")"
python3 - "${DSC_FILE}" "${SRC_DL_DIR}" <<'PY'
import hashlib
import os
import sys

dsc_path = sys.argv[1]
dl_dir = sys.argv[2]

in_sha256 = False
expected = []
with open(dsc_path, "r", encoding="utf-8") as fh:
    for line in fh:
        stripped = line.rstrip("\n")
        if stripped.startswith("Checksums-Sha256:"):
            in_sha256 = True
            continue
        if in_sha256:
            if not stripped.startswith(" "):
                break
            parts = stripped.split()
            if len(parts) == 3:
                expected.append((parts[0], int(parts[1]), parts[2]))

if not expected:
    raise SystemExit("No Checksums-Sha256 entries found in .dsc")

for digest, size, fname in expected:
    fpath = os.path.join(dl_dir, fname)
    if not os.path.isfile(fpath):
        raise SystemExit(f"Missing source file referenced by .dsc: {fname}")
    actual_size = os.path.getsize(fpath)
    if actual_size != size:
        raise SystemExit(f"Size mismatch for {fname}: expected {size}, got {actual_size}")
    h = hashlib.sha256()
    with open(fpath, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    actual_digest = h.hexdigest()
    if actual_digest != digest:
        raise SystemExit(f"SHA256 mismatch for {fname}: expected {digest}, got {actual_digest}")
    print(f"Verified {fname}: sha256={actual_digest} size={actual_size}")
PY

BUILD_ROOT="${WORK_DIR}/build"
mkdir -p "${BUILD_ROOT}"
SRC_TREE="${BUILD_ROOT}/${SOURCE_PACKAGE}-src"

echo "===> Extracting source package"
dpkg-source --no-check -x "${DSC_FILE}" "${SRC_TREE}"

echo "===> Installing build dependencies from debian/control"
apt-get build-dep -y "${SRC_TREE}"

TARGET_VERSION="${SOURCE_VERSION}${BACKPORT_SUFFIX}"
echo "===> Adding backport changelog entry: ${TARGET_VERSION} (${DIST})"
(
    cd "${SRC_TREE}"
    DEBEMAIL="zhfreal@users.noreply.github.com" \
    DEBFULLNAME="zhfreal" \
    dch --force-bad-version \
        --newversion "${TARGET_VERSION}" \
        --distribution "${DIST}" \
        --force-distribution \
        "Backport OpenSSH ${SOURCE_VERSION} from Ubuntu Launchpad for Ubuntu 26.04 (${DIST})."
)

if ! id -u builder >/dev/null 2>&1; then
    useradd -m -s /bin/bash builder
fi
chown -R builder:builder "${BUILD_ROOT}"

NPROC="$(nproc)"
echo "===> Building binary .deb packages as unprivileged builder (${NPROC} jobs)"
su -s /bin/bash builder -c "cd '${SRC_TREE}' && DEB_BUILD_PROFILES='noudeb' DEB_BUILD_OPTIONS='parallel=${NPROC}' dpkg-buildpackage -us -uc -b -rfakeroot"

echo "===> Collecting built .deb packages into ${OUT_DIR}"
shopt -s nullglob
DEBS=("${BUILD_ROOT}"/*.deb)
shopt -u nullglob

if [ ${#DEBS[@]} -eq 0 ]; then
    echo "Error: No .deb packages produced in ${BUILD_ROOT}" >&2
    exit 1
fi

for deb in "${DEBS[@]}"; do
    base="$(basename "${deb}")"
    cp -f "${deb}" "${OUT_DIR}/${base}"
    chmod 0644 "${OUT_DIR}/${base}"
    if [ -n "${HOST_UID:-}" ] && [ -n "${HOST_GID:-}" ]; then
        chown "${HOST_UID}:${HOST_GID}" "${OUT_DIR}/${base}"
    fi
done

echo "===> Built package metadata summary:"
for deb in "${OUT_DIR}"/*.deb; do
    [ -f "${deb}" ] || continue
    echo "--- $(basename "${deb}") ---"
    dpkg-deb -f "${deb}" Package Version Architecture Depends
done

echo "===> OpenSSH build completed successfully."
