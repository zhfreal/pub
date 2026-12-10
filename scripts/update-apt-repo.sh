#!/usr/bin/env bash
# ==============================================================================
# zhfreal/pub Signed APT Repository Generator (GitHub Pages)
#
# Generates and GPG-signs an APT repository tree for Ubuntu 26.04 (resolute)
# using the same GPG signing pattern as zhfreal/polardns.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

REPO_DIR=""
DIST="resolute"
DEB_DIR=""
GPG_KEY="${GPG_KEY:-}"
KEEP_VERSIONS=5
BASE_URL="${BASE_URL:-https://zhfreal.github.io/pub}"
ARCHITECTURES="amd64 arm64"

show_help() {
    cat <<EOF
zhfreal/pub APT Repository Generator

Usage: $(basename "$0") [OPTIONS]

Options:
  --repo-dir <dir>       Target GitHub Pages repository directory (required)
  --dist <codename>      APT suite/codename (default: ${DIST})
  --deb-dir <dir>        Directory containing .deb files to add
  --gpg-key <key>        GPG key ID or fingerprint for signing metadata
  --keep-versions <N>       Max versions to retain per package/arch (default: ${KEEP_VERSIONS})
  --architectures <list>    Space-separated APT architectures (default: ${ARCHITECTURES})
  --base-url <url>          Public base URL (default: ${BASE_URL})
  -h, --help             Show this help message

Environment:
  GPG_PASSPHRASE         Optional passphrase for the GPG signing key
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --repo-dir)
            REPO_DIR="$2"
            shift 2
            ;;
        --repo-dir=*)
            REPO_DIR="${1#*=}"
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
        --deb-dir)
            DEB_DIR="$2"
            shift 2
            ;;
        --deb-dir=*)
            DEB_DIR="${1#*=}"
            shift
            ;;
        --gpg-key)
            GPG_KEY="$2"
            shift 2
            ;;
        --gpg-key=*)
            GPG_KEY="${1#*=}"
            shift
            ;;
        --keep-versions)
            KEEP_VERSIONS="$2"
            shift 2
            ;;
        --keep-versions=*)
            KEEP_VERSIONS="${1#*=}"
            shift
            ;;
        --architectures)
            ARCHITECTURES="$2"
            shift 2
            ;;
        --architectures=*)
            ARCHITECTURES="${1#*=}"
            shift
            ;;
        --base-url)
            BASE_URL="$2"
            shift 2
            ;;
        --base-url=*)
            BASE_URL="${1#*=}"
            shift
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            exit 1
            ;;
    esac
done

if [ -z "${REPO_DIR}" ]; then
    echo "Error: --repo-dir is required" >&2
    exit 1
fi

mkdir -p "${REPO_DIR}"
REPO_DIR="$(cd "${REPO_DIR}" && pwd)"
BASE_URL="${BASE_URL%/}"

GPG_PASS_FILE=""
cleanup() {
    if [ -n "${GPG_PASS_FILE}" ] && [ -f "${GPG_PASS_FILE}" ]; then
        rm -f "${GPG_PASS_FILE}"
    fi
}
trap cleanup EXIT

if [ -n "${GPG_PASSPHRASE:-}" ]; then
    GPG_PASS_FILE="$(mktemp "${TMPDIR:-/tmp}/pub-gpg-pass.XXXXXX")"
    chmod 0600 "${GPG_PASS_FILE}"
    printf '%s' "${GPG_PASSPHRASE}" > "${GPG_PASS_FILE}"
fi

gpg_cmd() {
    local args=(--batch --yes --pinentry-mode loopback)
    if [ -n "${GPG_PASS_FILE}" ] && [ -s "${GPG_PASS_FILE}" ]; then
        args+=(--passphrase-file "${GPG_PASS_FILE}")
    fi
    gpg "${args[@]}" "$@"
}

if [ -n "${GPG_KEY}" ]; then
    if ! command -v gpg >/dev/null 2>&1; then
        echo "Error: gpg not found for --gpg-key" >&2
        exit 1
    fi
    gpg_cmd --armor --export "${GPG_KEY}" > "${REPO_DIR}/gpg.key"
    echo "===> Exported GPG public key to ${REPO_DIR}/gpg.key"
fi

prune_old_debs() {
    local pool_root="$1"
    local keep="$2"
    [ -d "${pool_root}" ] || return 0

    local -A groups=()
    local f pkg arch
    while IFS= read -r -d '' f; do
        pkg="$(dpkg-deb -f "$f" Package)"
        arch="$(dpkg-deb -f "$f" Architecture)"
        groups["${pkg}:${arch}"]+="$f"$'\n'
    done < <(find "${pool_root}" -type f -name '*.deb' -print0)

    local key files_str sorted=()
    for key in "${!groups[@]}"; do
        files_str="${groups[$key]}"
        mapfile -t sorted < <(
            while IFS= read -r path; do
                [ -n "${path}" ] || continue
                printf '%s\t%s\n' "$(dpkg-deb -f "${path}" Version)" "${path}"
            done <<< "${files_str}" | python3 -c '
import functools, subprocess, sys

def cmp_ver(a, b):
    va, _ = a
    vb, _ = b
    if va == vb:
        return 0
    r = subprocess.run(["dpkg", "--compare-versions", va, "gt", vb]).returncode
    return -1 if r == 0 else 1

rows = [line.rstrip("\n").split("\t", 1) for line in sys.stdin if "\t" in line]
rows.sort(key=functools.cmp_to_key(cmp_ver))
for _, path in rows:
    print(path)
'
        )
        local i
        for (( i=keep; i<${#sorted[@]}; i++ )); do
            echo "Pruning old .deb: $(basename "${sorted[$i]}")"
            rm -f "${sorted[$i]}"
        done
    done
}

update_apt_dist() {
    local dist="$1"
    local apt_root="${REPO_DIR}/apt"
    local pool_root="${apt_root}/pool/${dist}/main"
    mkdir -p "${pool_root}"

    if [ -n "${DEB_DIR}" ] && [ -d "${DEB_DIR}" ]; then
        shopt -s nullglob
        local debs=("${DEB_DIR}"/*.deb)
        shopt -u nullglob
        local f src pkg bucket_dir
        for f in "${debs[@]}"; do
            [ -f "${f}" ] || continue
            src="$(dpkg-deb -f "${f}" Source || true)"
            src="${src%% *}"
            if [ -z "${src}" ]; then
                pkg="$(dpkg-deb -f "${f}" Package)"
                src="${pkg}"
            fi
            bucket_dir="${pool_root}/${src:0:1}/${src}"
            mkdir -p "${bucket_dir}"
            cp -f "${f}" "${bucket_dir}/"
        done
    fi

    prune_old_debs "${pool_root}" "${KEEP_VERSIONS}"

    if ! command -v dpkg-scanpackages >/dev/null 2>&1 || ! command -v apt-ftparchive >/dev/null 2>&1; then
        echo "Error: dpkg-scanpackages and apt-ftparchive are required to build APT metadata." >&2
        exit 1
    fi

    (
        cd "${apt_root}"
        local arch comp_dir
        for arch in ${ARCHITECTURES}; do
            comp_dir="dists/${dist}/main/binary-${arch}"
            mkdir -p "${comp_dir}"
            dpkg-scanpackages --multiversion --arch "${arch}" "pool/${dist}" > "${comp_dir}/Packages"
            gzip -9 -k -f "${comp_dir}/Packages"
            xz -9 -k -f "${comp_dir}/Packages"
        done

        local rel_dir="dists/${dist}"
        rm -f "${rel_dir}/Release" "${rel_dir}/Release.gpg" "${rel_dir}/InRelease"
        apt-ftparchive \
            -o "APT::FTPArchive::Release::Origin=zhfreal-pub" \
            -o "APT::FTPArchive::Release::Label=zhfreal-pub" \
            -o "APT::FTPArchive::Release::Suite=${dist}" \
            -o "APT::FTPArchive::Release::Codename=${dist}" \
            -o "APT::FTPArchive::Release::Architectures=${ARCHITECTURES}" \
            -o "APT::FTPArchive::Release::Components=main" \
            -o "APT::FTPArchive::Release::Description=zhfreal Public Ubuntu ${dist} APT Repository" \
            release "${rel_dir}" > "${rel_dir}/Release.tmp"
        mv -f "${rel_dir}/Release.tmp" "${rel_dir}/Release"

        if [ -n "${GPG_KEY}" ]; then
            gpg_cmd --local-user "${GPG_KEY}" --digest-algo SHA512 --clearsign \
                -o "${rel_dir}/InRelease" "${rel_dir}/Release"
            gpg_cmd --local-user "${GPG_KEY}" --digest-algo SHA512 --armor --detach-sign \
                -o "${rel_dir}/Release.gpg" "${rel_dir}/Release"
        fi
    )

    echo "===> Updated APT suite '${dist}' in ${apt_root}/dists/${dist}"
}

update_apt_dist "${DIST}"

if [ -f "${REPO_ROOT}/packaging/repo/index.html" ]; then
    cp -f "${REPO_ROOT}/packaging/repo/index.html" "${REPO_DIR}/index.html"
fi
touch "${REPO_DIR}/.nojekyll"

echo "===> APT repository updated successfully at ${REPO_DIR} (${BASE_URL})"
