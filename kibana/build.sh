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
  IMAGE_TAG       kibana:<KIBANA_VERSION>-node-<NODE_VERSION>-brotli-<BROTLI_VERSION>-patched
                  (omits -patched when no npm patches are applied)

Environment overrides:
  BUILDER_IMAGE, NODE_VERSION, BROTLI_VERSION, NPM_PATCHES,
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

NPM_SUMMARY="$("${NODE_BIN}" -e "
const { execFileSync } = require(\"child_process\");
const TARGETS = {
  \"form-data\": { 4: \"4.0.7\", 3: \"3.0.6\", 2: \"2.5.7\" },
  \"axios\": { 1: \"1.23.0\", 0: \"0.36.0\" },
  \"lodash\": { 4: \"4.18.1\" },
  \"handlebars\": { 4: \"4.7.10\" },
  \"cross-spawn\": { 7: \"7.1.2\", 6: \"6.0.10\" },
  \"basic-ftp\": { 5: \"5.3.1\" },
  \"node-forge\": { 1: \"1.6.0\" },
  \"js-yaml\": { 3: \"3.15.3\", 4: \"4.3.3\" },
  \"brace-expansion\": { 1: \"1.1.22\", 2: \"2.1.8\", 3: \"3.0.10\" },
  \"minimatch\": { 3: \"3.1.5\", 4: \"4.2.6\", 5: \"5.1.9\", 6: \"6.2.3\", 7: \"7.4.9\", 8: \"8.0.7\", 9: \"9.0.9\" },
  \"joi\": { 17: \"17.13.9\" },
  \"linkify-it\": { 3: \"3.0.3\", 4: \"4.0.1\", 5: \"5.0.5\" },
  \"markdown-it\": { 12: \"12.3.2\", 13: \"13.0.2\", 14: \"14.5.0\" },
  \"ws\": { 7: \"7.5.16\", 8: \"8.23.4\" },
  \"picomatch\": { 2: \"2.3.2\", 3: \"3.0.2\", 4: \"4.0.7\" },
  \"tar-fs\": { 2: \"2.1.6\", 3: \"3.1.5\" }
};
function parse(v) {
  return String(v).split(\"-\")[0].split(\".\").map(n => parseInt(n, 10) || 0);
}
function cmp(a, b) {
  const pa = parse(a), pb = parse(b);
  for (let i = 0; i < 3; i++) {
    if (pa[i] !== pb[i]) return pa[i] < pb[i] ? -1 : 1;
  }
  return 0;
}
const detected = [];
const patches = [];
for (const [pkg, map] of Object.entries(TARGETS)) {
  const out = execFileSync(\"find\", [\"/usr/share/kibana\", \"-type\", \"f\", \"-path\", \"*/node_modules/\" + pkg + \"/package.json\"], { encoding: \"utf8\" }).trim();
  if (!out) continue;
  const byMajor = new Map();
  for (const f of out.split(\"\n\").filter(Boolean)) {
    const v = require(f).version;
    const major = parse(v)[0];
    if (!byMajor.has(major)) byMajor.set(major, []);
    byMajor.get(major).push(v);
  }
  for (const major of [...byMajor.keys()].sort((a, b) => a - b)) {
    const versions = [...new Set(byMajor.get(major))].sort(cmp);
    const lowest = versions[0];
    detected.push(pkg + \"=\" + lowest);
    const target = map[major];
    if (!target) {
      console.error(\"ERROR: unsupported \" + pkg + \" major version \" + lowest + \" (no same-major target defined)\");
      process.exit(1);
    }
    if (cmp(lowest, target) < 0) {
      patches.push(pkg + \"=\" + target);
    }
  }
}
console.log(\"ORIG_NPM_VERSIONS=\" + detected.join(\" \"));
console.log(\"AUTO_NPM_PATCHES=\" + patches.join(\" \"));
")"

echo "OS_ID=${ID}"
echo "OS_VERSION_ID=${VERSION_ID}"
echo "GLIBC_LINE=${GLIBC_LINE}"
echo "NODE_BIN_PATH=${NODE_BIN}"
echo "NODE_VERSION=${NODE_VER}"
echo "ORIG_BROTLI=${BROTLI_VER}"
echo "NODE_ARCH=${NODE_ARCH}"
echo "${NPM_SUMMARY}"
')"

DETECTED_OS_ID=""
DETECTED_OS_VERSION_ID=""
DETECTED_GLIBC_LINE=""
DETECTED_NODE_BIN_PATH=""
DETECTED_NODE_VERSION=""
DETECTED_ORIG_BROTLI=""
DETECTED_NODE_ARCH=""
DETECTED_ORIG_NPM_VERSIONS=""
DETECTED_AUTO_NPM_PATCHES=""

while IFS='=' read -r key value; do
    case "${key}" in
        OS_ID) DETECTED_OS_ID="${value}" ;;
        OS_VERSION_ID) DETECTED_OS_VERSION_ID="${value}" ;;
        GLIBC_LINE) DETECTED_GLIBC_LINE="${value}" ;;
        NODE_BIN_PATH) DETECTED_NODE_BIN_PATH="${value}" ;;
        NODE_VERSION) DETECTED_NODE_VERSION="${value}" ;;
        ORIG_BROTLI) DETECTED_ORIG_BROTLI="${value}" ;;
        NODE_ARCH) DETECTED_NODE_ARCH="${value}" ;;
        ORIG_NPM_VERSIONS) DETECTED_ORIG_NPM_VERSIONS="${value}" ;;
        AUTO_NPM_PATCHES) DETECTED_AUTO_NPM_PATCHES="${value}" ;;
    esac
done <<< "${DISCOVERY_OUTPUT}"

DETECTED_BUILDER_IMAGE="${DETECTED_OS_ID}:${DETECTED_OS_VERSION_ID}"

BUILDER_IMAGE="${BUILDER_IMAGE:-${DETECTED_BUILDER_IMAGE}}"
NODE_BIN_PATH="${NODE_BIN_PATH:-${DETECTED_NODE_BIN_PATH}}"

if [ -z "${NODE_VERSION:-}" ]; then
    case "${DETECTED_NODE_VERSION}" in
        20.[0-9].*|20.1[0-9].*|20.20.[0-1])
            # Upgrade Node.js 20.x to 20.20.2 (same ABI 115) for CVE-2025-55130
            NODE_VERSION="20.20.2"
            ;;
        *)
            NODE_VERSION="${DETECTED_NODE_VERSION}"
            ;;
    esac
fi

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

if [ -z "${NPM_PATCHES+set}" ]; then
    NPM_PATCHES="${DETECTED_AUTO_NPM_PATCHES}"
fi

if [ -n "${EXPLICIT_IMAGE_TAG}" ]; then
    IMAGE_TAG="${EXPLICIT_IMAGE_TAG}"
elif [ -n "${NPM_PATCHES}" ]; then
    IMAGE_TAG="${IMAGE_TAG:-kibana:${KIBANA_VERSION}-node-${NODE_VERSION}-brotli-${BROTLI_VERSION}-patched}"
else
    IMAGE_TAG="${IMAGE_TAG:-kibana:${KIBANA_VERSION}-node-${NODE_VERSION}-brotli-${BROTLI_VERSION}}"
fi

echo ""
echo "=== Building patched Kibana image ==="
echo "  BASE_IMAGE:    ${BASE_IMAGE}"
echo "  BASE_DIGEST:   ${BASE_DIGEST}"
echo "  DETECTED_OS:   ${DETECTED_BUILDER_IMAGE} (${DETECTED_GLIBC_LINE})"
echo "  BUILDER_IMAGE: ${BUILDER_IMAGE}"
echo "  NODE_BIN_PATH: ${NODE_BIN_PATH}"
echo "  NODE_PATCH:    ${DETECTED_NODE_VERSION} -> ${NODE_VERSION} (${DETECTED_NODE_ARCH})"
echo "  BROTLI_PATCH:  ${DETECTED_ORIG_BROTLI} -> ${BROTLI_VERSION}"
echo "  NPM_DETECTED:  ${DETECTED_ORIG_NPM_VERSIONS:-none}"
echo "  NPM_PATCHES:   ${NPM_PATCHES:-none}"
echo "  IMAGE_TAG:     ${IMAGE_TAG}"
echo "  BUILD_JOBS:    ${BUILD_JOBS:-auto}"
echo "  UBUNTU_MIRROR: ${UBUNTU_MIRROR}"
echo "  CONTEXT:       ${SCRIPT_DIR}"

BUILD_ARGS=(
    --build-arg "KIBANA_VERSION=${KIBANA_VERSION}"
    --build-arg "BUILDER_IMAGE=${BUILDER_IMAGE}"
    --build-arg "NODE_VERSION=${NODE_VERSION}"
    --build-arg "BROTLI_VERSION=${BROTLI_VERSION}"
    --build-arg "NPM_PATCHES=${NPM_PATCHES}"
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
