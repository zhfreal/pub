#!/usr/bin/env bash
# ==============================================================================
# Xray-core Universal Debian / Ubuntu (.deb) Package Builder
#
# Builds XZ-compressed universal .deb packages (Debian 12+, Ubuntu 20.04+) for:
#   - architectures: amd64, arm64, i386, armhf
#   - binary root  : /usr/lib/Xray-core/ (xray + geoip/geosite *.dat)
#   - symlink      : /usr/bin/xray -> ../lib/Xray-core/xray
#   - user/group   : xray:xray
#   - config/state : /etc/xray/config.json, /etc/default/xray, /var/lib/xray/,
#                    /var/log/xray/, /etc/logrotate.d/xray
#   - systemd unit : /usr/lib/systemd/system/xray.service,
#                    /usr/lib/systemd/system/xray@.service
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUB_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VERSION=""
REVISION="1"
ARCH="all"
BIN_DIR="${PUB_ROOT}/dist-xray"
SRC_DIR=""
OUT_DIR="${PUB_ROOT}/dist-pkg/xray"

show_help() {
    cat <<EOF
Xray-core Universal .deb Package Builder (Debian 12+, Ubuntu 20.04+)

Usage: $(basename "$0") [OPTIONS]

Options:
  --version <ver>     Xray-core version/tag (e.g. v26.11.9+patch9) (required)
  --revision <rev>    Debian package revision (default: ${REVISION})
  --arch <list>       Architectures: amd64, arm64, i386, armhf, comma-list, or all
  --bin-dir <dir>     Directory containing xray-linux-<arch> and *.dat (default: ${BIN_DIR})
  --src-dir <dir>     Optional Xray-core source dir for README.md
  --out-dir <dir>     Output directory for .deb files (default: ${OUT_DIR})
  -h, --help          Show this help message
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --version)
            VERSION="$2"
            shift 2
            ;;
        --version=*)
            VERSION="${1#*=}"
            shift
            ;;
        --revision)
            REVISION="$2"
            shift 2
            ;;
        --revision=*)
            REVISION="${1#*=}"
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
        --bin-dir)
            BIN_DIR="$2"
            shift 2
            ;;
        --bin-dir=*)
            BIN_DIR="${1#*=}"
            shift
            ;;
        --src-dir)
            SRC_DIR="$2"
            shift 2
            ;;
        --src-dir=*)
            SRC_DIR="${1#*=}"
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
        *)
            echo "Error: Unknown option '$1'" >&2
            exit 1
            ;;
    esac
done

if [ -z "${VERSION}" ]; then
    echo "Error: --version is required" >&2
    exit 1
fi

if ! command -v dpkg-deb >/dev/null 2>&1; then
    echo "Error: dpkg-deb is required to build .deb packages." >&2
    exit 1
fi

DEB_VERSION="${VERSION#v}"
DEB_VERSION="$(printf '%s' "${DEB_VERSION}" | sed -E 's/-patch([0-9]+)/+patch\1/g')"
FULL_DEB_VERSION="${DEB_VERSION}-${REVISION}"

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

mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
BIN_DIR="$(cd "${BIN_DIR}" && pwd)"

DAT_FILES=(
    "geoip.dat"
    "geoip-lite.dat"
    "geoip-only-cn-private.dat"
    "geosite.dat"
    "geosite-lite.dat"
)

for dat in "${DAT_FILES[@]}"; do
    if [ ! -s "${BIN_DIR}/${dat}" ]; then
        echo "Error: Missing asset file ${BIN_DIR}/${dat}" >&2
        exit 1
    fi
done

verify_binary() {
    local bin_path="$1"
    local arch="$2"

    if [ ! -f "${bin_path}" ]; then
        echo "Error: Binary not found: ${bin_path}" >&2
        return 1
    fi

    local ldd_out=""
    ldd_out="$(ldd "${bin_path}" 2>&1 || true)"
    if [[ "${ldd_out}" != *"not a dynamic executable"* ]] && [[ "${ldd_out}" != *"statically linked"* ]]; then
        echo "Error: Binary is not statically linked (${bin_path}): ${ldd_out}" >&2
        return 1
    fi

    if command -v file >/dev/null 2>&1; then
        local file_info=""
        file_info="$(file -b "${bin_path}")"
        if [ "${arch}" = "amd64" ] && [[ "${file_info}" != *"x86-64"* ]]; then
            echo "Error: Expected x86-64 ELF for ${bin_path}, got: ${file_info}" >&2
            return 1
        fi
        if [ "${arch}" = "arm64" ] && [[ "${file_info}" != *"ARM aarch64"* ]]; then
            echo "Error: Expected ARM aarch64 ELF for ${bin_path}, got: ${file_info}" >&2
            return 1
        fi
        if [ "${arch}" = "i386" ] && { [[ "${file_info}" != *"32-bit"* ]] || { [[ "${file_info}" != *"80386"* ]] && [[ "${file_info}" != *"i386"* ]]; }; }; then
            echo "Error: Expected 32-bit x86 ELF for ${bin_path}, got: ${file_info}" >&2
            return 1
        fi
        if [ "${arch}" = "armhf" ] && { [[ "${file_info}" != *"32-bit"* ]] || [[ "${file_info}" != *"ARM"* ]] || [[ "${file_info}" == *"aarch64"* ]]; }; then
            echo "Error: Expected 32-bit ARM ELF for ${bin_path}, got: ${file_info}" >&2
            return 1
        fi
    fi
}

generate_copyright() {
    local dest="$1"
    cat > "${dest}" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: Xray-core
Source: https://github.com/XTLS/Xray-core

Files: *
Copyright: Project X Contributors
License: MPL-2.0
 On Debian and Ubuntu systems, the complete text of the Mozilla Public
 License 2.0 can be found in /usr/share/common-licenses/MPL-2.0 or at
 https://www.mozilla.org/en-US/MPL/2.0/.
EOF
}

build_one_deb() {
    local arch="$1"
    local bin_path="${BIN_DIR}/xray-linux-${arch}"
    verify_binary "${bin_path}" "${arch}"

    local stage_dir
    stage_dir="$(mktemp -d "${TMPDIR:-/tmp}/xray-deb-${arch}.XXXXXX")"
    trap 'rm -rf "${stage_dir}"' RETURN

    chmod 0755 "${stage_dir}"
    install -d -m 0755 \
        "${stage_dir}/DEBIAN" \
        "${stage_dir}/etc" \
        "${stage_dir}/etc/default" \
        "${stage_dir}/etc/logrotate.d" \
        "${stage_dir}/etc/xray" \
        "${stage_dir}/usr" \
        "${stage_dir}/usr/bin" \
        "${stage_dir}/usr/lib" \
        "${stage_dir}/usr/lib/Xray-core" \
        "${stage_dir}/usr/lib/systemd" \
        "${stage_dir}/usr/lib/systemd/system" \
        "${stage_dir}/usr/share" \
        "${stage_dir}/usr/share/doc" \
        "${stage_dir}/usr/share/doc/xray" \
        "${stage_dir}/usr/share/doc/xray/examples"

    install -m 0755 "${bin_path}" "${stage_dir}/usr/lib/Xray-core/xray"
    for dat in "${DAT_FILES[@]}"; do
        install -m 0644 "${BIN_DIR}/${dat}" "${stage_dir}/usr/lib/Xray-core/${dat}"
    done
    ln -s "../lib/Xray-core/xray" "${stage_dir}/usr/bin/xray"

    install -m 0644 "${PUB_ROOT}/packaging/xray/common/xray.service" \
        "${stage_dir}/usr/lib/systemd/system/xray.service"
    install -m 0644 "${PUB_ROOT}/packaging/xray/common/xray@.service" \
        "${stage_dir}/usr/lib/systemd/system/xray@.service"
    install -m 0644 "${PUB_ROOT}/packaging/xray/common/xray.default" \
        "${stage_dir}/etc/default/xray"
    install -m 0644 "${PUB_ROOT}/packaging/xray/common/xray.logrotate" \
        "${stage_dir}/etc/logrotate.d/xray"
    install -m 0640 "${PUB_ROOT}/packaging/xray/common/config.json" \
        "${stage_dir}/etc/xray/config.json"
    install -m 0644 "${PUB_ROOT}/packaging/xray/common/config.json" \
        "${stage_dir}/usr/share/doc/xray/examples/config.json"

    if [ -n "${SRC_DIR}" ] && [ -f "${SRC_DIR}/README.md" ]; then
        install -m 0644 "${SRC_DIR}/README.md" "${stage_dir}/usr/share/doc/xray/README.md"
    fi
    generate_copyright "${stage_dir}/usr/share/doc/xray/copyright"
    chmod 0644 "${stage_dir}/usr/share/doc/xray/copyright"

    cat > "${stage_dir}/DEBIAN/conffiles" <<'EOF'
/etc/default/xray
/etc/logrotate.d/xray
/etc/xray/config.json
EOF
    install -m 0755 "${PUB_ROOT}/packaging/xray/deb/postinst" "${stage_dir}/DEBIAN/postinst"
    install -m 0755 "${PUB_ROOT}/packaging/xray/deb/prerm" "${stage_dir}/DEBIAN/prerm"
    install -m 0755 "${PUB_ROOT}/packaging/xray/deb/postrm" "${stage_dir}/DEBIAN/postrm"

    (
        cd "${stage_dir}"
        find usr -type f | LC_ALL=C sort | xargs md5sum > DEBIAN/md5sums
    )

    local installed_size_kb
    installed_size_kb="$(du -sk "${stage_dir}/usr" "${stage_dir}/etc" | awk '{s+=$1} END {print s}')"

    cat > "${stage_dir}/DEBIAN/control" <<EOF
Package: xray
Version: ${FULL_DEB_VERSION}
Section: net
Priority: optional
Architecture: ${arch}
Maintainer: zhfreal <zhfreal@users.noreply.github.com>
Homepage: https://github.com/XTLS/Xray-core
Installed-Size: ${installed_size_kb}
Depends: ca-certificates, libcap2-bin
Recommends: systemd, logrotate
Description: Xray, Penetrates Everything (patched static build)
 A platform for building proxies to bypass network restrictions, supporting
 VLESS, REALITY, XTLS, VMess, Trojan, Shadowsocks, and mux transports.
 .
 Installs the Xray binary and geoip/geosite *.dat assets under
 /usr/lib/Xray-core/ (with /usr/bin/xray symlink), runs as the dedicated
 system user/group \`xray\`, grants CAP_NET_BIND_SERVICE, CAP_NET_ADMIN, and
 CAP_NET_RAW, ships xray.service and xray@.service systemd units (multi-instance
 confdir /etc/xray/<instance>/), and provides a VLESS-TCP-REALITY sample
 configuration at /etc/xray/config.json.
EOF

    local out_deb="${OUT_DIR}/xray_${FULL_DEB_VERSION}_${arch}.deb"
    dpkg-deb --root-owner-group -Zxz --build "${stage_dir}" "${out_deb}"
    echo "===> Built: ${out_deb} ($(du -h "${out_deb}" | awk '{print $1}'))"
}

for a in "${ARCHES[@]}"; do
    build_one_deb "${a}"
done

echo ""
echo "All requested Xray-core .deb packages built in ${OUT_DIR}:"
ls -lh "${OUT_DIR}/"*.deb
