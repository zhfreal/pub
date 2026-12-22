#!/usr/bin/env bash
# ==============================================================================
# Xray-core .deb Verification Script (Debian 12+ / Ubuntu 20.04+)
#
# Installs the built xray_*_amd64.deb in a clean container and verifies:
#   - system user & group `xray` with nologin/false shell
#   - /usr/lib/Xray-core/ binary + 5 *.dat files + /usr/bin/xray symlink
#   - /var/lib/xray/*.dat and /var/log/xray owned by xray:xray
#   - /etc/default/xray, /etc/logrotate.d/xray, /etc/xray/config.json (640 root:xray)
#   - /usr/lib/systemd/system/xray.service & xray@.service settings & capabilities
#   - file capabilities on /usr/lib/Xray-core/xray via getcap
#   - `xray version` and `xray run -test` on sample VLESS-TCP-REALITY config
#   - config preservation across reinstall and clean purge
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUB_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

DEB_DIR="${PUB_ROOT}/dist-pkg/xray"
EXPECTED_VERSION=""
UBUNTU_IMAGE="ubuntu:24.04"

show_help() {
    cat <<EOF
Xray-core .deb Verification Script

Usage: $(basename "$0") [OPTIONS]

Options:
  --deb-dir <dir>            Directory containing xray_*_amd64.deb (default: ${DEB_DIR})
  --expected-version <ver>   Expected dpkg package version (optional)
  --image <docker-image>     Container image to verify in (default: ${UBUNTU_IMAGE})
  -h, --help                 Show this help message
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --deb-dir)
            DEB_DIR="$2"
            shift 2
            ;;
        --deb-dir=*)
            DEB_DIR="${1#*=}"
            shift
            ;;
        --expected-version)
            EXPECTED_VERSION="$2"
            shift 2
            ;;
        --expected-version=*)
            EXPECTED_VERSION="${1#*=}"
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
        *)
            echo "Error: Unknown option '$1'" >&2
            exit 1
            ;;
    esac
done

if [ ! -d "${DEB_DIR}" ]; then
    echo "Error: --deb-dir does not exist: ${DEB_DIR}" >&2
    exit 1
fi
DEB_DIR="$(cd "${DEB_DIR}" && pwd)"

echo "============================================================"
echo "Verifying xray .deb package in ${UBUNTU_IMAGE}"
echo "============================================================"

docker run --rm \
    --cap-add=SETFCAP --cap-add=NET_ADMIN --cap-add=NET_RAW \
    -e EXPECTED_VERSION="${EXPECTED_VERSION}" \
    -v "${DEB_DIR}:/pkg:ro" \
    "${UBUNTU_IMAGE}" \
    bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends /pkg/xray_*_amd64.deb

if [ -n "${EXPECTED_VERSION}" ]; then
    actual="$(dpkg-query -W -f="\${Version} \${Status}" xray)"
    echo "Installed xray: ${actual}"
    test "${actual}" = "${EXPECTED_VERSION} install ok installed"
fi

id xray
getent group xray
getent passwd xray | grep -E "/usr/sbin/nologin|/bin/false"

test -x /usr/lib/Xray-core/xray
test -L /usr/bin/xray
test "$(readlink -f /usr/bin/xray)" = "/usr/lib/Xray-core/xray"

for dat in geoip.dat geoip-lite.dat geoip-only-cn-private.dat geosite.dat geosite-lite.dat; do
    test -s "/usr/lib/Xray-core/${dat}"
    test -s "/var/lib/xray/${dat}"
    test "$(stat -c "%U:%G" "/var/lib/xray/${dat}")" = "xray:xray"
done

test "$(stat -c "%a %U:%G" /var/lib/xray)" = "750 xray:xray"
test "$(stat -c "%a %U:%G" /var/log/xray)" = "750 xray:xray"
test "$(stat -c "%a %U:%G" /etc/xray/config.json)" = "640 root:xray"

grep -q "^XRAY_LOCATION_ASSET=/var/lib/xray/$" /etc/default/xray
grep -q "^/var/log/xray/\*\.log$" /etc/logrotate.d/xray
grep -q "su xray xray" /etc/logrotate.d/xray

test -f /usr/lib/systemd/system/xray.service
grep -q "^User=xray$" /usr/lib/systemd/system/xray.service
grep -q "^Group=xray$" /usr/lib/systemd/system/xray.service
grep -q "CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW" /usr/lib/systemd/system/xray.service
grep -q "^ExecStart=/usr/lib/Xray-core/xray run -config /etc/xray/config.json$" /usr/lib/systemd/system/xray.service

test -f /usr/lib/systemd/system/xray@.service
grep -q "^User=xray$" /usr/lib/systemd/system/xray@.service
grep -q "^Group=xray$" /usr/lib/systemd/system/xray@.service
grep -q "CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW" /usr/lib/systemd/system/xray@.service
grep -q "^ExecStart=/usr/lib/Xray-core/xray run -confdir /etc/xray/%i/$" /usr/lib/systemd/system/xray@.service

caps="$(getcap /usr/lib/Xray-core/xray)"
echo "File capabilities: ${caps}"
grep -q "cap_net_bind_service" <<<"${caps}"
grep -q "cap_net_admin" <<<"${caps}"
grep -q "cap_net_raw" <<<"${caps}"

/usr/bin/xray version

# Populate UUID and x25519 privateKey on a copy of /etc/xray/config.json and run -test
uuid="$(/usr/bin/xray uuid)"
priv="$(/usr/bin/xray x25519 | awk -F: "tolower(\$1) ~ /private/ {gsub(/^[[:space:]]+/, \"\", \$2); print \$2; exit}")"
test -n "${uuid}"
test -n "${priv}"

sed -e "s/\"id\": \"\"/\"id\": \"${uuid}\"/" \
    -e "s/\"privateKey\": \"\"/\"privateKey\": \"${priv}\"/" \
    /etc/xray/config.json > /tmp/test-config.json

XRAY_LOCATION_ASSET=/var/lib/xray/ /usr/bin/xray run -test -config /tmp/test-config.json
mkdir -p /tmp/test-confdir
cp /tmp/test-config.json /tmp/test-confdir/01-config.json
XRAY_LOCATION_ASSET=/var/lib/xray/ /usr/bin/xray run -test -confdir /tmp/test-confdir/

# Verify conffile preservation on reinstall & clean purge
sed -i "s/\"loglevel\": \"warning\"/\"loglevel\": \"info\"/" /etc/xray/config.json
apt-get install -y --reinstall --no-install-recommends /pkg/xray_*_amd64.deb
grep -q "\"loglevel\": \"info\"" /etc/xray/config.json

apt-get purge -y xray
test ! -d /var/lib/xray
test ! -d /var/log/xray
echo "Xray .deb verification PASSED in ${HOSTNAME}."
'
