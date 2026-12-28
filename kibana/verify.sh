#!/usr/bin/env bash
set -euo pipefail

DEFAULT_KIBANA="${EXPECTED_KIBANA:-7.17.29}"
DEFAULT_BROTLI="${EXPECTED_BROTLI:-1.1.1}"
DEFAULT_FORM_DATA="${EXPECTED_FORM_DATA:-4.0.7}"
IMAGE_TAG="${1:-kibana:${DEFAULT_KIBANA}-brotli-${DEFAULT_BROTLI}-form-data-${DEFAULT_FORM_DATA}}"

if ! docker image inspect "${IMAGE_TAG}" >/dev/null 2>&1; then
    echo "Image '${IMAGE_TAG}' not found locally; pulling..."
    docker pull "${IMAGE_TAG}"
fi

LABEL_KIBANA="$(docker image inspect --format '{{index .Config.Labels "com.elastic.kibana.version"}}' "${IMAGE_TAG}" 2>/dev/null || true)"
LABEL_NODE="$(docker image inspect --format '{{index .Config.Labels "org.nodejs.version"}}' "${IMAGE_TAG}" 2>/dev/null || true)"
LABEL_BROTLI="$(docker image inspect --format '{{index .Config.Labels "org.brotli.version"}}' "${IMAGE_TAG}" 2>/dev/null || true)"
HAS_LABEL_FORM_DATA="$(docker image inspect --format '{{range $k, $v := .Config.Labels}}{{if eq $k "org.npmjs.form-data.version"}}yes{{end}}{{end}}' "${IMAGE_TAG}" 2>/dev/null || true)"
LABEL_FORM_DATA="$(docker image inspect --format '{{index .Config.Labels "org.npmjs.form-data.version"}}' "${IMAGE_TAG}" 2>/dev/null || true)"

EXPECTED_NODE="${2:-${EXPECTED_NODE:-${LABEL_NODE:-20.19.2}}}"
EXPECTED_BROTLI="${3:-${EXPECTED_BROTLI:-${LABEL_BROTLI:-1.1.1}}}"
case "${EXPECTED_BROTLI}" in
    1.0.[0-9]|1.1.0|1.2.0)
        echo "FAIL: Brotli ${EXPECTED_BROTLI} is affected by CVE-2026-111497 (fixed in 1.0.10, 1.1.1, 1.2.1)" >&2
        exit 1
        ;;
esac
EXPECTED_KIBANA="${4:-${EXPECTED_KIBANA:-${LABEL_KIBANA:-7.17.29}}}"
if [ "${5+set}" = "set" ]; then
    EXPECTED_FORM_DATA="$5"
elif [ "${EXPECTED_FORM_DATA+set}" = "set" ]; then
    EXPECTED_FORM_DATA="${EXPECTED_FORM_DATA}"
elif [ "${HAS_LABEL_FORM_DATA}" = "yes" ]; then
    EXPECTED_FORM_DATA="${LABEL_FORM_DATA}"
else
    EXPECTED_FORM_DATA="4.0.7"
fi
if [ -n "${EXPECTED_FORM_DATA}" ]; then
    case "${EXPECTED_FORM_DATA}" in
        0.*|1.*|2.[0-4].*|2.5.[0-3]|3.0.[0-3]|4.0.[0-3])
            echo "FAIL: form-data ${EXPECTED_FORM_DATA} is affected by CVE-2025-7783 (fixed in 2.5.4+, 3.0.4+, 4.0.4+)" >&2
            exit 1
            ;;
    esac
fi

NODE_BIN="$(docker run --rm --entrypoint /bin/bash "${IMAGE_TAG}" -c '
if [ -x /usr/share/kibana/node/bin/node ]; then
    echo "/usr/share/kibana/node/bin/node"
elif [ -x /usr/share/kibana/node/glibc-217/bin/node ]; then
    echo "/usr/share/kibana/node/glibc-217/bin/node"
else
    find /usr/share/kibana/node -maxdepth 4 -name node -type f -executable 2>/dev/null | sed -n '1p' || true
fi
')"

if [ -z "${NODE_BIN}" ]; then
    echo "FAIL: could not locate bundled node binary under /usr/share/kibana/node in ${IMAGE_TAG}" >&2
    exit 1
fi

echo "=== Verifying ${IMAGE_TAG} ==="
echo "Expected: Kibana=${EXPECTED_KIBANA}, Node=${EXPECTED_NODE}, Brotli=${EXPECTED_BROTLI}, form-data=${EXPECTED_FORM_DATA:-none}"
echo "Node binary: ${NODE_BIN}"
echo ""

# 1. Version Check
echo "--- [1/6] Node & Brotli version check ---"
VERSION_OUTPUT="$(docker run --rm --entrypoint "${NODE_BIN}" "${IMAGE_TAG}" \
    -p "({ node: process.versions.node, brotli: process.versions.brotli, arch: process.arch, modules: process.versions.modules, v8: process.versions.v8, openssl: process.versions.openssl, icu: process.versions.icu })")"
echo "${VERSION_OUTPUT}"

docker run --rm --entrypoint "${NODE_BIN}" "${IMAGE_TAG}" -e "
const expectedNode = '${EXPECTED_NODE}';
const expectedBrotli = '${EXPECTED_BROTLI}';
if (process.versions.node !== expectedNode) {
    console.error('FAIL: expected node ' + expectedNode + ', got ' + process.versions.node);
    process.exit(1);
}
if (process.versions.brotli !== expectedBrotli) {
    console.error('FAIL: expected brotli ' + expectedBrotli + ', got ' + process.versions.brotli);
    process.exit(1);
}
console.log('PASS: version check OK');
"
echo ""

# 2. Dynamic Linking & Brotli Functional Check
echo "--- [2/6] Dynamic linking & zlib Brotli functional check ---"
LDD_OUTPUT="$(docker run --rm --entrypoint /bin/bash "${IMAGE_TAG}" -c "ldd ${NODE_BIN}")"
echo "${LDD_OUTPUT}"
if echo "${LDD_OUTPUT}" | grep -qi "not found"; then
    echo "FAIL: missing shared library detected in ldd output"
    exit 1
fi
echo "PASS: ldd check OK (no missing libraries)"

docker run --rm --entrypoint "${NODE_BIN}" "${IMAGE_TAG}" -e "
const z = require('zlib');
if (typeof z.createBrotliDecompress !== 'function') {
    console.error('FAIL: zlib.createBrotliDecompress is not a function');
    process.exit(1);
}
const input = Buffer.from('kibana-cve-2026-111497-brotli-roundtrip-check');
const compressed = z.brotliCompressSync(input);
const decompressed = z.brotliDecompressSync(compressed);
if (!input.equals(decompressed)) {
    console.error('FAIL: brotli round-trip mismatch');
    process.exit(1);
}
console.log('zlib brotli OK');
"
echo ""

# 3. form-data (CVE-2025-7783) Remediation & Functional Check
echo "--- [3/6] form-data (CVE-2025-7783) remediation & functional check ---"
docker run --rm \
    -e "EXPECTED_FORM_DATA=${EXPECTED_FORM_DATA}" \
    -e "NODE_BIN=${NODE_BIN}" \
    --entrypoint /bin/bash "${IMAGE_TAG}" -c '
set -euo pipefail
PKGS="$(find /usr/share/kibana -type f -path "*/node_modules/form-data/package.json" | sort || true)"
if [ -z "${EXPECTED_FORM_DATA}" ]; then
    if [ -n "${PKGS}" ]; then
        echo "FAIL: expected no form-data packages under /usr/share/kibana, found:"
        echo "${PKGS}"
        exit 1
    fi
    echo "PASS: no form-data packages found under /usr/share/kibana"
    exit 0
fi

if [ -z "${PKGS}" ]; then
    echo "FAIL: expected form-data ${EXPECTED_FORM_DATA}, but no node_modules/form-data found under /usr/share/kibana"
    exit 1
fi

while IFS= read -r pkg; do
    [ -n "${pkg}" ] || continue
    dir="$(dirname "${pkg}")"
    fd_js="${dir}/lib/form_data.js"
    actual_ver="$("${NODE_BIN}" -p "require(\"${pkg}\").version")"
    echo "Found ${dir} (version=${actual_ver})"
    if [ "${actual_ver}" != "${EXPECTED_FORM_DATA}" ]; then
        echo "FAIL: expected form-data ${EXPECTED_FORM_DATA} at ${dir}, got ${actual_ver}"
        exit 1
    fi
    case "${actual_ver}" in
        0.*|1.*|2.[0-4].*|2.5.[0-3]|3.0.[0-3]|4.0.[0-3])
            echo "FAIL: form-data ${actual_ver} at ${dir} is affected by CVE-2025-7783"
            exit 1
            ;;
    esac
    if [ ! -f "${fd_js}" ]; then
        echo "FAIL: missing ${fd_js}"
        exit 1
    fi
    if grep -q "Math.random" "${fd_js}"; then
        echo "FAIL: ${fd_js} still uses Math.random"
        exit 1
    fi
    if ! grep -q "crypto" "${fd_js}"; then
        echo "FAIL: ${fd_js} does not reference crypto"
        exit 1
    fi
    for check_file in "${pkg}" "${fd_js}"; do
        owner="$(stat -c "%U:%G" "${check_file}")"
        if [ "${owner}" != "kibana:root" ]; then
            echo "FAIL: expected kibana:root ownership on ${check_file}, got ${owner}"
            exit 1
        fi
    done
    "${NODE_BIN}" -e "
        const fs = require(\"fs\");
        const FormData = require(\"${dir}\");
        const f1 = new FormData();
        const f2 = new FormData();
        const b1 = f1.getBoundary();
        const b2 = f2.getBoundary();
        if (!b1 || !b2 || b1 === b2) {
            console.error(\"FAIL: invalid or non-unique boundaries:\", b1, b2);
            process.exit(1);
        }
        f1.append(\"k\", \"v\");
        const buf = f1.getBuffer().toString(\"utf8\");
        if (!buf.includes(b1) || !buf.includes(\"v\")) {
            console.error(\"FAIL: getBuffer output missing boundary or value\");
            process.exit(1);
        }
        if (fs.existsSync(\"/usr/share/kibana/node_modules/axios\")) {
            require(\"/usr/share/kibana/node_modules/axios\");
        }
        console.log(\"PASS: form-data functional check OK (boundary=\" + b1 + \")\");
    "
done <<< "${PKGS}"
'
echo ""

# 4. File Permissions, Ownership & Runtime User Check
echo "--- [4/6] File permissions, ownership & runtime user check ---"
DEFAULT_USER="$(docker run --rm --entrypoint /usr/bin/id "${IMAGE_TAG}" -un)"
echo "Default container user: ${DEFAULT_USER}"
if [ "${DEFAULT_USER}" != "kibana" ]; then
    echo "FAIL: expected default user 'kibana', got '${DEFAULT_USER}'"
    exit 1
fi

LS_OUTPUT="$(docker run --rm --entrypoint /bin/ls "${IMAGE_TAG}" -la "${NODE_BIN}")"
echo "${LS_OUTPUT}"

STAT_OUTPUT="$(docker run --rm --entrypoint /usr/bin/stat "${IMAGE_TAG}" -c '%A %U:%G' "${NODE_BIN}")"
echo "stat: ${STAT_OUTPUT}"
if [ "${STAT_OUTPUT}" != "-rwxr-xr-x kibana:root" ]; then
    echo "FAIL: expected '-rwxr-xr-x kibana:root', got '${STAT_OUTPUT}'"
    exit 1
fi
echo "PASS: permissions, ownership & user check OK"
echo ""

# 5. No Build Toolchain Leakage Check
echo "--- [5/6] Build toolchain absence check ---"
docker run --rm --entrypoint /bin/bash "${IMAGE_TAG}" -c '
FOUND=0
for tool in gcc g++ gcc-10 g++-10 make; do
    if command -v "${tool}" >/dev/null 2>&1; then
        echo "FAIL: build tool found in final image: $(command -v "${tool}")"
        FOUND=1
    fi
done
if [ "${FOUND}" -ne 0 ]; then
    exit 1
fi
echo "PASS: no build tools found in final image"
'
echo ""

# 6. Kibana Compatibility Smoke Test
echo "--- [6/6] Kibana compatibility smoke test ---"
docker run --rm --entrypoint "${NODE_BIN}" "${IMAGE_TAG}" \
    /usr/share/kibana/src/setup_node_env/node_version_validator.js
echo "PASS: node_version_validator.js exited 0"

KIBANA_VER_OUT="$(docker run --rm --entrypoint /usr/share/kibana/bin/kibana "${IMAGE_TAG}" --version)"
echo "kibana --version: ${KIBANA_VER_OUT}"
if ! echo "${KIBANA_VER_OUT}" | grep -Fxq -- "${EXPECTED_KIBANA}"; then
    echo "FAIL: expected kibana version line '${EXPECTED_KIBANA}', got '${KIBANA_VER_OUT}'"
    exit 1
fi
echo "PASS: kibana --version check OK"

if [ -n "${ELASTICSEARCH_HOSTS:-}" ]; then
    echo "ELASTICSEARCH_HOSTS is set (${ELASTICSEARCH_HOSTS}); running live /api/status smoke test..."
    CONTAINER_ID="$(docker create \
        -e "ELASTICSEARCH_HOSTS=${ELASTICSEARCH_HOSTS}" \
        -p 127.0.0.1::5601 \
        "${IMAGE_TAG}")"
    cleanup() {
        docker rm -f "${CONTAINER_ID}" >/dev/null 2>&1 || true
    }
    trap cleanup EXIT

    docker start "${CONTAINER_ID}" >/dev/null

    HOST_PORT="$(docker port "${CONTAINER_ID}" 5601/tcp | sed -n '1p' | awk -F: '{print $NF}')"
    STATUS_URL="http://127.0.0.1:${HOST_PORT}/api/status"
    OK=0
    for i in $(seq 1 30); do
        HTTP_CODE="$(curl -s --max-time 5 -o /dev/null -w '%{http_code}' "${STATUS_URL}" || true)"
        if [ "${HTTP_CODE}" = "200" ]; then
            echo "PASS: ${STATUS_URL} returned HTTP 200 (attempt ${i})"
            OK=1
            break
        fi
        sleep 5
    done
    if [ "${OK}" -ne 1 ]; then
        echo "FAIL: ${STATUS_URL} did not return HTTP 200"
        docker logs "${CONTAINER_ID}" || true
        exit 1
    fi
else
    echo "INFO: Skipping live /api/status smoke test (ELASTICSEARCH_HOSTS is unset)."
fi

echo ""
echo "=== All checks PASSED for ${IMAGE_TAG} ==="
