#!/usr/bin/env bash
# ==============================================================================
# Mihomo .deb Verification Script (Debian 12+ / Ubuntu 20.04+)
#
# Installs the built mihomo_*_amd64.deb in a clean container and verifies:
#   - system user & group `mihomo` with nologin/false shell and /var/lib/mihomo home
#   - /usr/bin/mihomo binary with `with_gvisor` tag
#   - /var/lib/mihomo owned by mihomo:mihomo (0750)
#   - /etc/mihomo/config.yaml (0640 root:mihomo) and example doc copy
#   - /usr/lib/systemd/system/mihomo.service settings & capabilities
#   - file capabilities on /usr/bin/mihomo via getcap
#   - `mihomo -v` and `mihomo -d /var/lib/mihomo -f <config> -t` as `mihomo` user
#   - config preservation across reinstall and clean purge
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUB_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

DEB_DIR="${PUB_ROOT}/dist-pkg/mihomo"
EXPECTED_VERSION=""
UBUNTU_IMAGE="ubuntu:24.04"

show_help() {
    cat <<EOF
Mihomo .deb Verification Script

Usage: $(basename "$0") [OPTIONS]

Options:
  --deb-dir <dir>            Directory containing mihomo_*_amd64.deb (default: ${DEB_DIR})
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
echo "Verifying mihomo .deb package in ${UBUNTU_IMAGE}"
echo "============================================================"

docker run --rm \
    --cap-add=SETFCAP --cap-add=NET_ADMIN --cap-add=NET_RAW \
    -e EXPECTED_VERSION="${EXPECTED_VERSION}" \
    -v "${DEB_DIR}:/pkg:ro" \
    "${UBUNTU_IMAGE}" \
    bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends /pkg/mihomo_*_amd64.deb

if [ -n "${EXPECTED_VERSION}" ]; then
    actual="$(dpkg-query -W -f="\${Version} \${Status}" mihomo)"
    echo "Installed mihomo: ${actual}"
    test "${actual}" = "${EXPECTED_VERSION} install ok installed"
fi

id mihomo
getent group mihomo
getent passwd mihomo | grep -E ":/var/lib/mihomo:(/usr/sbin/nologin|/bin/false)$"

test -x /usr/bin/mihomo
test -s /etc/mihomo/config.yaml
dpkg-deb -c /pkg/mihomo_*_amd64.deb | grep -q "\./usr/share/doc/mihomo/examples/config\.yaml$"
test "$(stat -c "%a %U:%G" /var/lib/mihomo)" = "750 mihomo:mihomo"
test "$(stat -c "%a %U:%G" /etc/mihomo)" = "755 root:mihomo"
test "$(stat -c "%a %U:%G" /etc/mihomo/config.yaml)" = "640 root:mihomo"

test -f /usr/lib/systemd/system/mihomo.service
grep -q "^User=mihomo$" /usr/lib/systemd/system/mihomo.service
grep -q "^Group=mihomo$" /usr/lib/systemd/system/mihomo.service
grep -q "CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW" /usr/lib/systemd/system/mihomo.service
grep -q "^ExecStart=/usr/bin/mihomo -d /var/lib/mihomo -f /etc/mihomo/config.yaml$" /usr/lib/systemd/system/mihomo.service

caps="$(getcap /usr/bin/mihomo)"
echo "File capabilities: ${caps}"
grep -q "cap_net_bind_service" <<<"${caps}"
grep -q "cap_net_admin" <<<"${caps}"
grep -q "cap_net_raw" <<<"${caps}"

ver_out="$(/usr/bin/mihomo -v)"
echo "${ver_out}"
grep -q "with_gvisor" <<<"${ver_out}"

cat > /tmp/test-config.yaml <<YAML
mixed-port: 7890
allow-lan: false
mode: rule
log-level: warning
YAML

su -s /bin/sh mihomo -c "/usr/bin/mihomo -d /var/lib/mihomo -f /tmp/test-config.yaml -t"

# Verify conffile preservation on reinstall & clean purge
echo "# keep-mihomo-user-config" >> /etc/mihomo/config.yaml
apt-get install -y --reinstall --no-install-recommends /pkg/mihomo_*_amd64.deb
grep -q "# keep-mihomo-user-config" /etc/mihomo/config.yaml

apt-get purge -y mihomo
test ! -d /var/lib/mihomo
echo "Mihomo .deb verification PASSED in ${HOSTNAME}."
'
