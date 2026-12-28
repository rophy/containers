#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN="${DRY_RUN:-0}"
POSITIONAL=()
while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            cat <<EOF
Usage: $0 [--dry-run] [KIBANA_VERSION] [IMAGE_TAG]

Defaults:
  KIBANA_VERSION  7.17.29
  IMAGE_TAG       kibana:<KIBANA_VERSION>-brotli-<TARGET_BROTLI_VERSION>-form-data-<TARGET_FORM_DATA_VERSION>
                  (omits -form-data-<ver> when form-data is absent or already patched)

Environment overrides:
  BUILDER_IMAGE, NODE_VERSION, BROTLI_VERSION, FORM_DATA_VERSION,
  NODE_BIN_PATH, IMAGE_TAG, BUILD_JOBS, UBUNTU_MIRROR, DRY_RUN=1
EOF
            exit 0
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

KIBANA_VERSION="${POSITIONAL[0]:-${KIBANA_VERSION:-7.17.29}}"
EXPLICIT_IMAGE_TAG="${POSITIONAL[1]:-}"
BASE_IMAGE="docker.elastic.co/kibana/kibana:${KIBANA_VERSION}"
BUILD_JOBS="${BUILD_JOBS:-}"
UBUNTU_MIRROR="${UBUNTU_MIRROR:-http://free.nchc.org.tw/ubuntu}"

echo "=== Inspecting base image: ${BASE_IMAGE} ==="
if ! docker image inspect "${BASE_IMAGE}" >/dev/null 2>&1; then
    echo "Base image not found locally; pulling ${BASE_IMAGE}..."
    docker pull "${BASE_IMAGE}"
fi

BASE_DIGEST="$(docker image inspect --format '{{if .RepoDigests}}{{index .RepoDigests 0}}{{else}}{{.Id}}{{end}}' "${BASE_IMAGE}")"

DISCOVERY_OUTPUT="$(docker run --rm --entrypoint /bin/bash "${BASE_IMAGE}" -c '
set -euo pipefail
. /etc/os-release
GLIBC_LINE="$(ldd --version | sed -n '\''1p'\'')"
NODE_BIN=""
if [ -x /usr/share/kibana/node/bin/node ]; then
    NODE_BIN="/usr/share/kibana/node/bin/node"
elif [ -x /usr/share/kibana/node/glibc-217/bin/node ]; then
    NODE_BIN="/usr/share/kibana/node/glibc-217/bin/node"
else
    NODE_BIN="$(find /usr/share/kibana/node -maxdepth 4 -name node -type f -executable 2>/dev/null | sed -n '\''1p'\'' || true)"
fi
if [ -z "${NODE_BIN}" ]; then
    echo "ERROR: could not locate bundled node binary under /usr/share/kibana/node" >&2
    exit 1
fi
NODE_INFO="$("${NODE_BIN}" -p "[process.versions.node, process.versions.brotli, process.arch].join(\"|\")")"
IFS="|" read -r NODE_VER BROTLI_VER NODE_ARCH <<< "${NODE_INFO}"
ORIG_FORM_DATA=""
FORM_DATA_DIRS="$(find /usr/share/kibana -type d -path "*/node_modules/form-data" -prune -print | sort || true)"
if [ -n "${FORM_DATA_DIRS}" ]; then
    FORM_DATA_VERSIONS=""
    FORM_DATA_MAJORS=""
    while IFS= read -r fd_dir; do
        [ -n "${fd_dir}" ] || continue
        fd_ver="$("${NODE_BIN}" -p "require(\"${fd_dir}/package.json\").version")"
        fd_major="${fd_ver%%.*}"
        if ! printf "%s\n" "${FORM_DATA_VERSIONS}" | grep -Fxq "${fd_ver}"; then
            FORM_DATA_VERSIONS="${FORM_DATA_VERSIONS:+${FORM_DATA_VERSIONS}
}${fd_ver}"
        fi
        if ! printf "%s\n" "${FORM_DATA_MAJORS}" | grep -Fxq "${fd_major}"; then
            FORM_DATA_MAJORS="${FORM_DATA_MAJORS:+${FORM_DATA_MAJORS}
}${fd_major}"
        fi
    done <<< "${FORM_DATA_DIRS}"
    MAJOR_COUNT="$(printf "%s\n" "${FORM_DATA_MAJORS}" | grep -c . || true)"
    if [ "${MAJOR_COUNT}" -gt 1 ]; then
        echo "ERROR: multiple form-data major versions found under /usr/share/kibana: $(printf "%s\n" "${FORM_DATA_VERSIONS}" | tr "\n" " ")" >&2
        exit 1
    fi
    ORIG_FORM_DATA="$(printf "%s\n" "${FORM_DATA_VERSIONS}" | sort -V | sed -n "1p")"
fi
echo "OS_ID=${ID}"
echo "OS_VERSION_ID=${VERSION_ID}"
echo "GLIBC_LINE=${GLIBC_LINE}"
echo "NODE_BIN_PATH=${NODE_BIN}"
echo "NODE_VERSION=${NODE_VER}"
echo "ORIG_BROTLI=${BROTLI_VER}"
echo "NODE_ARCH=${NODE_ARCH}"
echo "ORIG_FORM_DATA=${ORIG_FORM_DATA}"
')"

DETECTED_OS_ID=""
DETECTED_OS_VERSION_ID=""
DETECTED_GLIBC_LINE=""
DETECTED_NODE_BIN_PATH=""
DETECTED_NODE_VERSION=""
DETECTED_ORIG_BROTLI=""
DETECTED_NODE_ARCH=""
DETECTED_ORIG_FORM_DATA=""

while IFS='=' read -r key value; do
    case "${key}" in
        OS_ID) DETECTED_OS_ID="${value}" ;;
        OS_VERSION_ID) DETECTED_OS_VERSION_ID="${value}" ;;
        GLIBC_LINE) DETECTED_GLIBC_LINE="${value}" ;;
        NODE_BIN_PATH) DETECTED_NODE_BIN_PATH="${value}" ;;
        NODE_VERSION) DETECTED_NODE_VERSION="${value}" ;;
        ORIG_BROTLI) DETECTED_ORIG_BROTLI="${value}" ;;
        NODE_ARCH) DETECTED_NODE_ARCH="${value}" ;;
        ORIG_FORM_DATA) DETECTED_ORIG_FORM_DATA="${value}" ;;
    esac
done <<< "${DISCOVERY_OUTPUT}"

DETECTED_BUILDER_IMAGE="${DETECTED_OS_ID}:${DETECTED_OS_VERSION_ID}"

BUILDER_IMAGE="${BUILDER_IMAGE:-${DETECTED_BUILDER_IMAGE}}"
NODE_BIN_PATH="${NODE_BIN_PATH:-${DETECTED_NODE_BIN_PATH}}"
NODE_VERSION="${NODE_VERSION:-${DETECTED_NODE_VERSION}}"

if [ -z "${BROTLI_VERSION:-}" ]; then
    case "${DETECTED_ORIG_BROTLI}" in
        1.0.[3-9])
            BROTLI_VERSION="1.0.10"
            ;;
        1.1.0)
            BROTLI_VERSION="1.1.1"
            ;;
        1.2.0)
            BROTLI_VERSION="1.2.1"
            ;;
        *)
            echo "ERROR: Detected Brotli version '${DETECTED_ORIG_BROTLI}' in ${BASE_IMAGE} is already patched or unmapped for CVE-2026-111497." >&2
            echo "If you want to force a specific version, re-run with BROTLI_VERSION=<version>." >&2
            exit 1
            ;;
    esac
fi

if [ -z "${FORM_DATA_VERSION+set}" ]; then
    case "${DETECTED_ORIG_FORM_DATA}" in
        "")
            FORM_DATA_VERSION=""
            ;;
        4.0.[0-6])
            FORM_DATA_VERSION="4.0.7"
            ;;
        3.0.[0-5])
            FORM_DATA_VERSION="3.0.6"
            ;;
        2.[0-4].*|2.5.[0-6])
            FORM_DATA_VERSION="2.5.7"
            ;;
        0.*|1.*)
            echo "ERROR: Detected form-data version '${DETECTED_ORIG_FORM_DATA}' in ${BASE_IMAGE} requires manual mapping for CVE-2025-7783." >&2
            echo "Re-run with FORM_DATA_VERSION=<version> (or FORM_DATA_VERSION=\"\" to skip)." >&2
            exit 1
            ;;
        *)
            FORM_DATA_VERSION=""
            ;;
    esac
fi

if [ -n "${EXPLICIT_IMAGE_TAG}" ]; then
    IMAGE_TAG="${EXPLICIT_IMAGE_TAG}"
elif [ -n "${FORM_DATA_VERSION}" ]; then
    IMAGE_TAG="${IMAGE_TAG:-kibana:${KIBANA_VERSION}-brotli-${BROTLI_VERSION}-form-data-${FORM_DATA_VERSION}}"
else
    IMAGE_TAG="${IMAGE_TAG:-kibana:${KIBANA_VERSION}-brotli-${BROTLI_VERSION}}"
fi

echo ""
echo "=== Building patched Kibana image ==="
echo "  BASE_IMAGE:      ${BASE_IMAGE}"
echo "  BASE_DIGEST:     ${BASE_DIGEST}"
echo "  DETECTED_OS:     ${DETECTED_BUILDER_IMAGE} (${DETECTED_GLIBC_LINE})"
echo "  BUILDER_IMAGE:   ${BUILDER_IMAGE}"
echo "  NODE_BIN_PATH:   ${NODE_BIN_PATH}"
echo "  NODE_VERSION:    ${NODE_VERSION} (${DETECTED_NODE_ARCH})"
echo "  BROTLI_PATCH:    ${DETECTED_ORIG_BROTLI} -> ${BROTLI_VERSION}"
echo "  FORM_DATA_PATCH: ${DETECTED_ORIG_FORM_DATA:-none} -> ${FORM_DATA_VERSION:-unchanged}"
echo "  IMAGE_TAG:       ${IMAGE_TAG}"
echo "  BUILD_JOBS:      ${BUILD_JOBS:-auto}"
echo "  UBUNTU_MIRROR:   ${UBUNTU_MIRROR}"
echo "  CONTEXT:         ${SCRIPT_DIR}"

BUILD_ARGS=(
    --build-arg "KIBANA_VERSION=${KIBANA_VERSION}"
    --build-arg "BUILDER_IMAGE=${BUILDER_IMAGE}"
    --build-arg "NODE_VERSION=${NODE_VERSION}"
    --build-arg "BROTLI_VERSION=${BROTLI_VERSION}"
    --build-arg "FORM_DATA_VERSION=${FORM_DATA_VERSION}"
    --build-arg "NODE_BIN_PATH=${NODE_BIN_PATH}"
    --build-arg "UBUNTU_MIRROR=${UBUNTU_MIRROR}"
)

if [ -n "${BUILD_JOBS}" ]; then
    BUILD_ARGS+=(--build-arg "BUILD_JOBS=${BUILD_JOBS}")
fi

if [ "${DRY_RUN}" = "1" ]; then
    echo ""
    echo "[DRY-RUN] docker build ${BUILD_ARGS[*]} -t ${IMAGE_TAG} ${SCRIPT_DIR}"
    exit 0
fi

docker build \
    "${BUILD_ARGS[@]}" \
    -t "${IMAGE_TAG}" \
    "${SCRIPT_DIR}"

echo "=== Successfully built ${IMAGE_TAG} ==="
