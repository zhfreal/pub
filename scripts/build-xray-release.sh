#!/usr/bin/env bash
# ==============================================================================
# Xray-core Linux Release Builder (amd64, arm64, i386, armhf)
#
# Replicates the build flags and asset layout of build-xray-new.sh for Linux
# packaging: CGO_ENABLED=0 static binaries + MetaCubeX geoip/geosite *.dat files.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUB_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

SRC_DIR=""
VERSION=""
ARCH="all"   # amd64, arm64, i386, armhf, comma-separated, or all
DIST_DIR="${PUB_ROOT}/dist-xray"

show_help() {
    cat <<EOF
Xray-core Linux Binary & Geo-Asset Builder

Usage: $(basename "$0") [OPTIONS]

Options:
  --src-dir <dir>     Path to Xray-core git checkout (required)
  --version <tag>     Version label for build metadata (default: git describe)
  --arch <list>       Architectures: amd64, arm64, i386, armhf, comma-list, or all
  --dist-dir <dir>    Output directory for binaries and *.dat files (default: ${DIST_DIR})
  -h, --help          Show this help message
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --src-dir)
            SRC_DIR="$2"
            shift 2
            ;;
        --src-dir=*)
            SRC_DIR="${1#*=}"
            shift
            ;;
        --version)
            VERSION="$2"
            shift 2
            ;;
        --version=*)
            VERSION="${1#*=}"
            shift
            ;;
        --arch)
            ARCH="$2"
            shift 2
            ;;
        --arch=*)
            ARCH="${1#*=}"
            shift
            ;;
        --dist-dir)
            DIST_DIR="$2"
            shift 2
            ;;
        --dist-dir=*)
            DIST_DIR="${1#*=}"
            shift
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            exit 1
            ;;
    esac
done

if [ -z "${SRC_DIR}" ] || [ ! -d "${SRC_DIR}" ]; then
    echo "Error: Valid --src-dir is required" >&2
    exit 1
fi
SRC_DIR="$(cd "${SRC_DIR}" && pwd)"

if ! command -v go >/dev/null 2>&1; then
    echo "Error: go toolchain is required" >&2
    exit 1
fi

ARCHES=()
if [ "${ARCH}" = "all" ]; then
    ARCHES=("amd64" "arm64" "i386" "armhf")
else
    IFS=',' read -r -a raw_arches <<< "${ARCH}"
    for a in "${raw_arches[@]}"; do
        case "${a}" in
            amd64|x86_64)               ARCHES+=("amd64") ;;
            arm64|aarch64)              ARCHES+=("arm64") ;;
            i386|i686|x86|386)          ARCHES+=("i386") ;;
            armhf|armv7|armv7l|armv7hl) ARCHES+=("armhf") ;;
            *)
                echo "Error: Invalid --arch '${a}'" >&2
                exit 1
                ;;
        esac
    done
fi

mkdir -p "${DIST_DIR}"
DIST_DIR="$(cd "${DIST_DIR}" && pwd)"

SHORT_HASH="$(git -C "${SRC_DIR}" rev-parse --short HEAD 2>/dev/null || echo "unknown")"
if [ -z "${VERSION}" ]; then
    VERSION="$(git -C "${SRC_DIR}" describe --tags --exact-match 2>/dev/null || git -C "${SRC_DIR}" describe --tags 2>/dev/null || echo "v0.0.0")"
fi

BUILD_STR="$(date +'%Y%m%d') ${SHORT_HASH} zhfreal patched as ${VERSION}"
LDFLAGS="-s -w -buildid= -X 'github.com/xtls/xray-core/core.build=${BUILD_STR}'"

echo "===> Downloading MetaCubeX geoip/geosite *.dat assets into ${DIST_DIR}"
DAT_BASE="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest"
for dat in geoip.dat geoip-lite.dat geosite.dat geosite-lite.dat; do
    if [ ! -s "${DIST_DIR}/${dat}" ]; then
        curl -fsSL --retry 5 --retry-delay 2 --retry-all-errors \
            -o "${DIST_DIR}/${dat}" "${DAT_BASE}/${dat}"
    fi
done
cp -f "${DIST_DIR}/geoip-lite.dat" "${DIST_DIR}/geoip-only-cn-private.dat"

for arch in "${ARCHES[@]}"; do
    out_bin="${DIST_DIR}/xray-linux-${arch}"
    echo "===> Building Xray-core (${VERSION}) for linux/${arch} -> ${out_bin}"
    case "${arch}" in
        amd64)
            (cd "${SRC_DIR}" && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 GOAMD64=v1 \
                go build -o "${out_bin}" -trimpath -buildvcs=false -gcflags="-l=4" -ldflags="${LDFLAGS}" ./main)
            ;;
        arm64)
            (cd "${SRC_DIR}" && CGO_ENABLED=0 GOOS=linux GOARCH=arm64 \
                go build -o "${out_bin}" -trimpath -buildvcs=false -gcflags="-l=4" -ldflags="${LDFLAGS}" ./main)
            ;;
        i386)
            (cd "${SRC_DIR}" && CGO_ENABLED=0 GOOS=linux GOARCH=386 \
                go build -o "${out_bin}" -trimpath -buildvcs=false -gcflags="-l=4" -ldflags="${LDFLAGS}" ./main)
            ;;
        armhf)
            (cd "${SRC_DIR}" && CGO_ENABLED=0 GOOS=linux GOARCH=arm GOARM=7 \
                go build -o "${out_bin}" -trimpath -buildvcs=false -gcflags="-l=4" -ldflags="${LDFLAGS}" ./main)
            ;;
    esac
    chmod 0755 "${out_bin}"
done

echo "===> Xray-core Linux build completed in ${DIST_DIR}:"
ls -lh "${DIST_DIR}"
