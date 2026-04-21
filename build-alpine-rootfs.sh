#!/usr/bin/env bash

set -euo pipefail

ALPINE_VERSION="${ALPINE_VERSION:-3.22}"
ALPINE_ARCH="${ALPINE_ARCH:-x86_64}"
MIRROR="${ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine}"
WORK_DIR="${WORK_DIR:-.work}"
APK_SCRIPTS="${APK_SCRIPTS:-no}"
PODMAN_RUNTIME="${PODMAN_RUNTIME:-no}"
STAGING_DIR="${1:-rootfs}"
PKGS=("${@:2}")

if [[ "${#PKGS[@]}" -eq 0 ]]; then
    PKGS=(alpine-baselayout busybox musl-utils ca-certificates)
fi

if [[ "${PODMAN_RUNTIME}" == "yes" ]]; then
    PKGS+=(podman)
fi

usage() {
    cat <<'EOF'
Usage:
  ./build-alpine-rootfs.sh [staging-dir] [packages...]

Environment:
  ALPINE_VERSION   Alpine release to use (default: 3.22)
  ALPINE_ARCH      Alpine architecture (default: x86_64)
  ALPINE_MIRROR    Alpine package mirror base URL
  WORK_DIR         Scratch directory for downloads and extracted tools
    APK_SCRIPTS      Run Alpine package scripts (default: no)
    PODMAN_RUNTIME   Include the Podman runtime package (default: no)

Examples:
  ./build-alpine-rootfs.sh out/rootfs
    PODMAN_RUNTIME=yes ./build-alpine-rootfs.sh out/rootfs
    ./build-alpine-rootfs.sh out/rootfs busybox alpine-baselayout ca-certificates podman
  ALPINE_VERSION=3.21 ALPINE_ARCH=aarch64 ./build-alpine-rootfs.sh out/rootfs
EOF
}

if [[ "${STAGING_DIR}" == "-h" || "${STAGING_DIR}" == "--help" ]]; then
    usage
    exit 0
fi

require_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "error: missing required command: $1" >&2
        exit 1
    fi
}

require_cmd curl
require_cmd tar
require_cmd find
require_cmd chmod

MAIN_REPO="${MIRROR}/v${ALPINE_VERSION}/main"
COMMUNITY_REPO="${MIRROR}/v${ALPINE_VERSION}/community"
APK_INDEX_URL="${MAIN_REPO}/${ALPINE_ARCH}/APKINDEX.tar.gz"

mkdir -p "${WORK_DIR}" "${STAGING_DIR}"

case "${APK_SCRIPTS}" in
    yes|no)
        ;;
    *)
        echo "error: APK_SCRIPTS must be 'yes' or 'no'" >&2
        exit 1
        ;;
esac

case "${PODMAN_RUNTIME}" in
    yes|no)
        ;;
    *)
        echo "error: PODMAN_RUNTIME must be 'yes' or 'no'" >&2
        exit 1
        ;;
esac

for pkg in "${PKGS[@]}"; do
    if [[ "${pkg}" == "podman" ]] && [[ "$(id -u)" -ne 0 ]]; then
        echo "error: podman requires a privileged build because Alpine installs file capabilities/xattrs for its runtime stack" >&2
        echo "hint: run the script as root, inside a privileged container, or omit podman for rootless staging" >&2
        exit 1
    fi
done

cleanup() {
    rm -rf "${WORK_DIR}/apk-tools-static"
}

trap cleanup EXIT

APK_INDEX_TAR="${WORK_DIR}/APKINDEX.tar.gz"
APK_INDEX_TXT="${WORK_DIR}/APKINDEX"

echo "Fetching APK index from ${APK_INDEX_URL}"
curl -fsSL "${APK_INDEX_URL}" -o "${APK_INDEX_TAR}"
tar -xOf "${APK_INDEX_TAR}" APKINDEX > "${APK_INDEX_TXT}"

APK_TOOLS_PKG="$(awk -F: '
    $1 == "P" { pkg = $2 }
    $1 == "V" { ver = $2 }
    pkg == "apk-tools-static" && ver != "" { print pkg "-" ver ".apk"; exit }
' "${APK_INDEX_TXT}")"

if [[ -z "${APK_TOOLS_PKG}" ]]; then
    echo "error: failed to resolve apk-tools-static from ${APK_INDEX_URL}" >&2
    exit 1
fi

APK_TOOLS_URL="${MAIN_REPO}/${ALPINE_ARCH}/${APK_TOOLS_PKG}"
APK_TOOLS_APK="${WORK_DIR}/${APK_TOOLS_PKG}"

echo "Fetching ${APK_TOOLS_URL}"
curl -fsSL "${APK_TOOLS_URL}" -o "${APK_TOOLS_APK}"

mkdir -p "${WORK_DIR}/apk-tools-static"
tar -xzf "${APK_TOOLS_APK}" -C "${WORK_DIR}/apk-tools-static" sbin/apk.static

APK_STATIC="${WORK_DIR}/apk-tools-static/sbin/apk.static"
REPOS_FILE="${WORK_DIR}/repositories"
APK_ARGS=(
    --arch "${ALPINE_ARCH}"
    --root "${STAGING_DIR}"
    --initdb
    --repositories-file "${REPOS_FILE}"
    --update-cache
    --allow-untrusted
)

cat > "${REPOS_FILE}" <<EOF
${MAIN_REPO}
${COMMUNITY_REPO}
EOF

mkdir -p "${STAGING_DIR}/etc/apk"
cp "${REPOS_FILE}" "${STAGING_DIR}/etc/apk/repositories"

echo "Initializing Alpine package database in ${STAGING_DIR}"
if [[ "${APK_SCRIPTS}" == "yes" ]]; then
    echo "Running package scripts is enabled; install hooks may require root or a working chroot"
else
    echo "Running package scripts is disabled for staging safety"
    APK_ARGS+=(--no-scripts)
fi

"${APK_STATIC}" "${APK_ARGS[@]}" add "${PKGS[@]}"

find "${STAGING_DIR}" -type d -exec chmod 755 {} +

echo
echo "Root tree created at ${STAGING_DIR}"
echo "Installed packages: ${PKGS[*]}"