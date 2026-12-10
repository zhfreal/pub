#!/usr/bin/env bash
# ==============================================================================
# OpenSSH .deb Verification Script for Ubuntu (24.04 noble / 26.04 resolute)
#
# Performs two isolated clean-container tests on built .deb packages:
#   Test A: Fresh install of openssh-common/client/server/sftp-server/ssh,
#           version checks, sshd -t config check, and a real loopback
#           public-key SSH authentication + command execution test.
#   Test B: Upgrade test from stock Ubuntu openssh to the newly built packages.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

DEB_DIR="${REPO_ROOT}/dist"
EXPECTED_VERSION="1:10.6p2-1ubuntu2~26.04.1"
EXPECTED_UPSTREAM="OpenSSH_10.6p2"
UBUNTU_IMAGE="ubuntu:26.04"
MODE="all"  # all | fresh | upgrade

show_help() {
    cat <<EOF
OpenSSH .deb Verification Script

Usage: $(basename "$0") [OPTIONS]

Options:
  --deb-dir <dir>            Directory containing built .deb files (default: ${DEB_DIR})
  --expected-version <ver>   Expected dpkg package version (default: ${EXPECTED_VERSION})
  --expected-upstream <str>  Expected ssh -V / sshd -V substring (default: ${EXPECTED_UPSTREAM})
  --image <docker-image>     Ubuntu container image to test in (default: ${UBUNTU_IMAGE})
  --mode <mode>              Host wrapper mode: all, fresh, or upgrade (default: ${MODE})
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
        --expected-upstream)
            EXPECTED_UPSTREAM="$2"
            shift 2
            ;;
        --expected-upstream=*)
            EXPECTED_UPSTREAM="${1#*=}"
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
        --mode)
            MODE="$2"
            shift 2
            ;;
        --mode=*)
            MODE="${1#*=}"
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

run_fresh_test() {
    echo "============================================================"
    echo "Test A: Fresh install + loopback SSH test in ${UBUNTU_IMAGE}"
    echo "============================================================"
    docker run --rm \
        -e EXPECTED_VERSION="${EXPECTED_VERSION}" \
        -e EXPECTED_UPSTREAM="${EXPECTED_UPSTREAM}" \
        -e UBUNTU_IMAGE="${UBUNTU_IMAGE}" \
        -v "${DEB_DIR}:/debs:ro" \
        "${UBUNTU_IMAGE}" \
        bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
    /debs/openssh-common_*.deb \
    /debs/openssh-client_*.deb \
    /debs/openssh-server_*.deb \
    /debs/openssh-sftp-server_*.deb \
    /debs/ssh_*.deb

for pkg in openssh-common openssh-client openssh-server openssh-sftp-server ssh; do
    actual="$(dpkg-query -W -f="\${Version} \${Status}" "${pkg}")"
    echo "Installed ${pkg}: ${actual}"
    if [[ "${actual}" != "${EXPECTED_VERSION} install ok installed" ]]; then
        echo "ERROR: ${pkg} expected ${EXPECTED_VERSION}, got ${actual}" >&2
        exit 1
    fi
done

ssh_ver="$(ssh -V 2>&1)"
sshd_ver="$(/usr/sbin/sshd -V 2>&1)"
echo "ssh -V:  ${ssh_ver}"
echo "sshd -V: ${sshd_ver}"
grep -q "${EXPECTED_UPSTREAM}" <<<"${ssh_ver}"
grep -q "${EXPECTED_UPSTREAM}" <<<"${sshd_ver}"

test -x /usr/lib/openssh/sftp-server
mkdir -p /run/sshd
/usr/sbin/sshd -t

# Loopback public-key SSH authentication & command execution test
useradd -m -s /bin/bash sshtest
usermod -p "*" sshtest
chmod 755 /home/sshtest
mkdir -p /home/sshtest/.ssh
ssh-keygen -q -t ed25519 -N "" -f /tmp/test_id_ed25519
cat /tmp/test_id_ed25519.pub > /home/sshtest/.ssh/authorized_keys
chown -R sshtest:sshtest /home/sshtest/.ssh
chmod 700 /home/sshtest/.ssh
chmod 600 /home/sshtest/.ssh/authorized_keys

/usr/sbin/sshd -p 2222 \
    -o ListenAddress=127.0.0.1 \
    -o UsePAM=no \
    -o PasswordAuthentication=no \
    -o PidFile=/tmp/sshd-test.pid

trap "kill \$(cat /tmp/sshd-test.pid) 2>/dev/null || true" EXIT

out="$(ssh -p 2222 -i /tmp/test_id_ed25519 \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    sshtest@127.0.0.1 "echo OPENSSH_LOOPBACK_OK")"
echo "Loopback SSH output: ${out}"
test "${out}" = "OPENSSH_LOOPBACK_OK"
echo "Test A PASSED."
'
}

run_upgrade_test() {
    echo "============================================================"
    echo "Test B: Upgrade from stock Ubuntu openssh in ${UBUNTU_IMAGE}"
    echo "============================================================"
    docker run --rm \
        -e EXPECTED_VERSION="${EXPECTED_VERSION}" \
        -e EXPECTED_UPSTREAM="${EXPECTED_UPSTREAM}" \
        -e UBUNTU_IMAGE="${UBUNTU_IMAGE}" \
        -v "${DEB_DIR}:/debs:ro" \
        "${UBUNTU_IMAGE}" \
        bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends openssh-server openssh-client

old_server="$(dpkg-query -W -f="\${Version}" openssh-server)"
old_client="$(dpkg-query -W -f="\${Version}" openssh-client)"
echo "Stock ${UBUNTU_IMAGE} versions: openssh-server=${old_server}, openssh-client=${old_client}"
dpkg --compare-versions "${old_server}" lt "${EXPECTED_VERSION}"
dpkg --compare-versions "${old_client}" lt "${EXPECTED_VERSION}"

apt-get install -y --no-install-recommends \
    /debs/openssh-common_*.deb \
    /debs/openssh-client_*.deb \
    /debs/openssh-server_*.deb \
    /debs/openssh-sftp-server_*.deb

for pkg in openssh-common openssh-client openssh-server openssh-sftp-server; do
    actual="$(dpkg-query -W -f="\${Version} \${Status}" "${pkg}")"
    echo "Upgraded ${pkg}: ${actual}"
    if [[ "${actual}" != "${EXPECTED_VERSION} install ok installed" ]]; then
        echo "ERROR: ${pkg} expected ${EXPECTED_VERSION}, got ${actual}" >&2
        exit 1
    fi
done

ssh_ver="$(ssh -V 2>&1)"
sshd_ver="$(/usr/sbin/sshd -V 2>&1)"
echo "Upgraded ssh -V:  ${ssh_ver}"
echo "Upgraded sshd -V: ${sshd_ver}"
grep -q "${EXPECTED_UPSTREAM}" <<<"${ssh_ver}"
grep -q "${EXPECTED_UPSTREAM}" <<<"${sshd_ver}"

mkdir -p /run/sshd
/usr/sbin/sshd -t
echo "Test B PASSED."
'
}

case "${MODE}" in
    all)
        run_fresh_test
        run_upgrade_test
        ;;
    fresh)
        run_fresh_test
        ;;
    upgrade)
        run_upgrade_test
        ;;
    *)
        echo "Error: Invalid --mode '${MODE}' (expected all, fresh, or upgrade)" >&2
        exit 1
        ;;
esac

echo "===> All requested verification tests passed!"
