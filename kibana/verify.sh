#!/usr/bin/env bash
set -euo pipefail

DEFAULT_KIBANA="${EXPECTED_KIBANA:-7.17.29}"
DEFAULT_NODE="${EXPECTED_NODE:-20.20.2}"
DEFAULT_BROTLI="${EXPECTED_BROTLI:-1.1.1}"
DEFAULT_NPM_PATCHES_VAL="axios=1.23.0 form-data=4.0.7 lodash=4.18.1 handlebars=4.7.10 cross-spawn=7.1.2 basic-ftp=5.3.1 node-forge=1.6.0 js-yaml=3.15.3 js-yaml=4.3.3 minimatch=3.1.5 brace-expansion=1.1.22 markdown-it=14.5.0 linkify-it=5.0.5 ws=8.23.4 picomatch=2.3.2 tar-fs=3.1.5"

if [ "${EXPECTED_NPM_PATCHES+set}" = "set" ]; then
    DEFAULT_NPM_PATCHES="${EXPECTED_NPM_PATCHES}"
else
    DEFAULT_NPM_PATCHES="${DEFAULT_NPM_PATCHES_VAL}"
fi

if [ -n "${DEFAULT_NPM_PATCHES}" ] && [ "${DEFAULT_NPM_PATCHES}" != "none" ]; then
    DEFAULT_IMAGE_TAG="kibana:${DEFAULT_KIBANA}-node-${DEFAULT_NODE}-brotli-${DEFAULT_BROTLI}-patched"
else
    DEFAULT_IMAGE_TAG="kibana:${DEFAULT_KIBANA}-node-${DEFAULT_NODE}-brotli-${DEFAULT_BROTLI}"
fi

IMAGE_TAG="${1:-${DEFAULT_IMAGE_TAG}}"

if ! docker image inspect "${IMAGE_TAG}" >/dev/null 2>&1; then
    echo "Image '${IMAGE_TAG}' not found locally; pulling..."
    docker pull "${IMAGE_TAG}"
fi

LABEL_KIBANA="$(docker image inspect --format '{{index .Config.Labels "com.elastic.kibana.version"}}' "${IMAGE_TAG}" 2>/dev/null || true)"
LABEL_NODE="$(docker image inspect --format '{{index .Config.Labels "org.nodejs.version"}}' "${IMAGE_TAG}" 2>/dev/null || true)"
LABEL_BROTLI="$(docker image inspect --format '{{index .Config.Labels "org.brotli.version"}}' "${IMAGE_TAG}" 2>/dev/null || true)"
HAS_LABEL_NPM="$(docker image inspect --format '{{range $k, $v := .Config.Labels}}{{if eq $k "org.npmjs.patched.packages"}}yes{{end}}{{end}}' "${IMAGE_TAG}" 2>/dev/null || true)"
LABEL_NPM="$(docker image inspect --format '{{index .Config.Labels "org.npmjs.patched.packages"}}' "${IMAGE_TAG}" 2>/dev/null || true)"

EXPECTED_NODE="${2:-${EXPECTED_NODE:-${LABEL_NODE:-${DEFAULT_NODE}}}}"
EXPECTED_BROTLI="${3:-${EXPECTED_BROTLI:-${LABEL_BROTLI:-${DEFAULT_BROTLI}}}}"
case "${EXPECTED_BROTLI}" in
    1.0.[0-9]|1.1.0|1.2.0)
        echo "FAIL: Brotli ${EXPECTED_BROTLI} is affected by CVE-2026-111497 (fixed in 1.0.10, 1.1.1, 1.2.1)" >&2
        exit 1
        ;;
esac
case "${EXPECTED_NODE}" in
    20.[0-9].*|20.1[0-9].*)
        echo "FAIL: Node.js ${EXPECTED_NODE} is affected by CVE-2025-55130 (fixed in 20.20.0+)" >&2
        exit 1
        ;;
esac

EXPECTED_KIBANA="${4:-${EXPECTED_KIBANA:-${LABEL_KIBANA:-${DEFAULT_KIBANA}}}}"
if [ "${5+set}" = "set" ]; then
    EXPECTED_NPM_PATCHES="$5"
elif [ "${EXPECTED_NPM_PATCHES+set}" = "set" ]; then
    EXPECTED_NPM_PATCHES="${EXPECTED_NPM_PATCHES}"
elif [ "${HAS_LABEL_NPM}" = "yes" ]; then
    EXPECTED_NPM_PATCHES="${LABEL_NPM}"
else
    EXPECTED_NPM_PATCHES="${DEFAULT_NPM_PATCHES}"
fi

NODE_BIN="$(docker run --rm --entrypoint /bin/bash "${IMAGE_TAG}" -c '
if [ -x /usr/share/kibana/node/bin/node ]; then
    echo "/usr/share/kibana/node/bin/node"
elif [ -x /usr/share/kibana/node/glibc-217/bin/node ]; then
    echo "/usr/share/kibana/node/glibc-217/bin/node"
else
    find /usr/share/kibana/node -maxdepth 4 -name node -type f -executable 2>/dev/null | sed -n "1p" || true
fi
')"

if [ -z "${NODE_BIN}" ]; then
    echo "FAIL: could not locate bundled node binary under /usr/share/kibana/node in ${IMAGE_TAG}" >&2
    exit 1
fi

echo "=== Verifying ${IMAGE_TAG} ==="
echo "Expected: Kibana=${EXPECTED_KIBANA}, Node=${EXPECTED_NODE}, Brotli=${EXPECTED_BROTLI}, npm-patches=${EXPECTED_NPM_PATCHES:-any-safe-or-absent}"
echo "Node binary: ${NODE_BIN}"
echo ""

# 1. Version & engines.node Check
echo "--- [1/6] Node, Brotli & engines.node version check ---"
VERSION_OUTPUT="$(docker run --rm --entrypoint "${NODE_BIN}" "${IMAGE_TAG}" \
    -p "({ node: process.versions.node, brotli: process.versions.brotli, arch: process.arch, modules: process.versions.modules, v8: process.versions.v8, openssl: process.versions.openssl, icu: process.versions.icu })")"
echo "${VERSION_OUTPUT}"

docker run --rm \
    -e "EXPECTED_NODE=${EXPECTED_NODE}" \
    -e "EXPECTED_BROTLI=${EXPECTED_BROTLI}" \
    -e "NODE_BIN=${NODE_BIN}" \
    --entrypoint /bin/bash "${IMAGE_TAG}" -c '
set -euo pipefail
"${NODE_BIN}" -e "
const expectedNode = process.env.EXPECTED_NODE;
const expectedBrotli = process.env.EXPECTED_BROTLI;
if (process.versions.node !== expectedNode) {
    console.error(\"FAIL: expected node \" + expectedNode + \", got \" + process.versions.node);
    process.exit(1);
}
if (process.versions.brotli !== expectedBrotli) {
    console.error(\"FAIL: expected brotli \" + expectedBrotli + \", got \" + process.versions.brotli);
    process.exit(1);
}
const pkg = require(\"/usr/share/kibana/package.json\");
const engineNode = pkg && pkg.engines && pkg.engines.node;
if (engineNode !== expectedNode) {
    console.error(\"FAIL: expected /usr/share/kibana/package.json engines.node=\" + expectedNode + \", got \" + engineNode);
    process.exit(1);
}
console.log(\"PASS: node, brotli & engines.node check OK\");
"
PKG_OWNER="$(stat -c "%U:%G" /usr/share/kibana/package.json)"
if [ "${PKG_OWNER}" != "kibana:root" ]; then
    echo "FAIL: expected kibana:root ownership on /usr/share/kibana/package.json, got ${PKG_OWNER}"
    exit 1
fi
'
echo ""

# 2. Dynamic Linking & Brotli Functional Check
echo "--- [2/6] Dynamic linking & zlib Brotli functional check ---"
LDD_OUTPUT="$(docker run --rm --entrypoint /bin/bash "${IMAGE_TAG}" -c "ldd ${NODE_BIN}")"
echo "${LDD_OUTPUT}"
if grep -qi "not found" <<< "${LDD_OUTPUT}"; then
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

# 3. Tracked npm CVE Remediation & Functional Check
echo "--- [3/6] npm CVE remediation & functional check ---"
docker run --rm \
    -e "EXPECTED_NPM_PATCHES=${EXPECTED_NPM_PATCHES}" \
    -e "NODE_BIN=${NODE_BIN}" \
    --entrypoint "${NODE_BIN}" "${IMAGE_TAG}" -e '
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const TRACKED = [
  "form-data", "axios", "lodash", "handlebars", "cross-spawn", "basic-ftp",
  "node-forge", "js-yaml", "brace-expansion", "minimatch",
  "linkify-it", "markdown-it", "ws", "picomatch", "tar-fs"
];
const expectedSpec = (process.env.EXPECTED_NPM_PATCHES || "").trim();

function parse(v) {
  return String(v).split("-")[0].split(".").map(n => parseInt(n, 10) || 0);
}
function cmp(a, b) {
  const pa = parse(a), pb = parse(b);
  for (let i = 0; i < 3; i++) {
    if (pa[i] !== pb[i]) return pa[i] < pb[i] ? -1 : 1;
  }
  return 0;
}
function vulnReason(pkg, ver) {
  const [maj] = parse(ver);
  if (pkg === "form-data") {
    if ((maj <= 2 && cmp(ver, "2.5.4") < 0) || (maj === 3 && cmp(ver, "3.0.4") < 0) || (maj === 4 && cmp(ver, "4.0.4") < 0)) {
      return "CVE-2025-7783 (fixed in 2.5.4+, 3.0.4+, 4.0.4+)";
    }
  } else if (pkg === "axios") {
    if ((maj === 0 && cmp(ver, "0.31.1") < 0) || (maj === 1 && cmp(ver, "1.15.2") < 0)) {
      return "CVE-2025-62718 / CVE-2026-42043 / CVE-2026-42044 / CVE-2026-42264 (fixed in 0.31.1+, 1.15.2+)";
    }
  } else if (pkg === "lodash") {
    if (maj === 4 && cmp(ver, "4.18.1") < 0) return "CVE-2026-4800 (fixed in 4.18.1+)";
  } else if (pkg === "handlebars") {
    if (maj === 4 && cmp(ver, "4.7.10") < 0) return "CVE-2026-106445 / CVE-2026-106446 (fixed in 4.7.10+)";
  } else if (pkg === "cross-spawn") {
    if ((maj <= 6 && cmp(ver, "6.0.7") < 0) || (maj === 7 && cmp(ver, "7.1.0") < 0)) return "CVE-2026-137199 (fixed in 6.0.7+, 7.1.0+)";
  } else if (pkg === "basic-ftp") {
    if (cmp(ver, "5.3.1") < 0) return "CVE-2026-27699 / CVE-2026-39983 (fixed in 5.3.1+)";
  } else if (pkg === "node-forge") {
    if (maj === 1 && cmp(ver, "1.5.0") < 0) return "CVE-2025-12816..CVE-2026-159083 (fixed in 1.5.0+)";
  } else if (pkg === "js-yaml") {
    if ((maj === 3 && cmp(ver, "3.15.2") < 0) || (maj === 4 && cmp(ver, "4.3.2") < 0)) return "CVE-2026-59869 / CVE-2026-84375 (fixed in 3.15.2+, 4.3.2+)";
  } else if (pkg === "brace-expansion") {
    if ((maj === 1 && cmp(ver, "1.1.20") < 0) || (maj === 2 && cmp(ver, "2.1.6") < 0) || (maj === 3 && cmp(ver, "3.0.8") < 0)) {
      return "CVE-2026-13149..CVE-2026-102278 (fixed in 1.1.20+, 2.1.6+, 3.0.8+)";
    }
  } else if (pkg === "minimatch") {
    if (
      (maj === 3 && cmp(ver, "3.1.4") < 0) ||
      (maj === 4 && cmp(ver, "4.2.6") < 0) ||
      (maj === 5 && cmp(ver, "5.1.8") < 0) ||
      (maj === 6 && cmp(ver, "6.2.3") < 0) ||
      (maj === 7 && cmp(ver, "7.4.9") < 0) ||
      (maj === 8 && cmp(ver, "8.0.7") < 0) ||
      (maj === 9 && cmp(ver, "9.0.7") < 0)
    ) {
      return "CVE-2026-26996 / CVE-2026-27903 / CVE-2026-27904 (fixed in 3.1.4+, 4.2.6+, 5.1.8+, 6.2.3+, 7.4.9+, 8.0.7+, 9.0.7+)";
    }
  } else if (pkg === "linkify-it") {
    if ((maj === 3 && cmp(ver, "3.0.3") < 0) || (maj === 4 && cmp(ver, "4.0.1") < 0) || (maj === 5 && cmp(ver, "5.0.2") < 0)) {
      return "CVE-2026-48801 / CVE-2026-59887 (fixed in 3.0.3+, 4.0.1+, 5.0.2+)";
    }
  } else if (pkg === "markdown-it") {
    if ((maj === 12 && cmp(ver, "12.3.2") < 0) || (maj === 13 && cmp(ver, "13.0.2") < 0) || (maj === 14 && cmp(ver, "14.3.3") < 0)) {
      return "CVE-2026-111758 / CVE-2026-111759 (fixed in 12.3.2+, 13.0.2+, 14.3.3+)";
    }
  } else if (pkg === "ws") {
    if ((maj === 7 && cmp(ver, "7.5.14") < 0) || (maj === 8 && cmp(ver, "8.23.0") < 0)) return "CVE-2026-48779 / CVE-2026-140009 (fixed in 7.5.14+, 8.23.0+)";
  } else if (pkg === "picomatch") {
    if ((maj === 2 && cmp(ver, "2.3.2") < 0) || (maj === 3 && cmp(ver, "3.0.2") < 0) || (maj === 4 && cmp(ver, "4.0.4") < 0)) {
      return "CVE-2026-33671 (fixed in 2.3.2+, 3.0.2+, 4.0.4+)";
    }
  } else if (pkg === "tar-fs") {
    if ((maj === 2 && cmp(ver, "2.1.4") < 0) || (maj === 3 && cmp(ver, "3.1.1") < 0)) return "CVE-2025-59343 (fixed in 2.1.4+, 3.1.1+)";
  }
  return null;
}

function findPackageDirs(pkg) {
  const out = execFileSync(
    "find",
    ["/usr/share/kibana", "-type", "f", "-path", "*/node_modules/" + pkg + "/package.json"],
    { encoding: "utf8" }
  ).trim();
  if (!out) return [];
  return [...new Set(out.split("\n").filter(Boolean).map(f => path.dirname(f)))].sort();
}

function checkOwnership(dir) {
  const bad = execFileSync(
    "find",
    [dir, "(", "!", "-user", "kibana", "-o", "!", "-group", "root", ")", "-print"],
    { encoding: "utf8" }
  ).trim();
  if (bad) {
    console.error("FAIL: non-kibana:root ownership under " + dir + ":\n" + bad.split("\n").slice(0, 5).join("\n"));
    process.exit(1);
  }
}

function smokeTest(pkg, dir) {
  const mod = require(dir);
  if (pkg === "form-data") {
    const fdJs = path.join(dir, "lib/form_data.js");
    const src = fs.readFileSync(fdJs, "utf8");
    if (src.includes("Math.random")) {
      throw new Error(fdJs + " still uses Math.random");
    }
    if (!src.includes("crypto")) {
      throw new Error(fdJs + " does not reference crypto");
    }
    const f1 = new mod(), f2 = new mod();
    const b1 = f1.getBoundary(), b2 = f2.getBoundary();
    if (!b1 || !b2 || b1 === b2) {
      throw new Error("invalid or non-unique boundaries: " + b1 + " vs " + b2);
    }
    f1.append("k", "v");
    const buf = f1.getBuffer().toString("utf8");
    if (!buf.includes(b1) || !buf.includes("v")) {
      throw new Error("getBuffer output missing boundary or value");
    }
  } else if (pkg === "axios") {
    const ax = typeof mod.create === "function" ? mod : mod.default;
    if (!ax || typeof ax.create !== "function") {
      throw new Error("axios.create missing");
    }
    const fdPath = "/usr/share/kibana/node_modules/form-data";
    if (fs.existsSync(fdPath)) {
      const FormData = require(fdPath);
      const fd = new FormData();
      const b = fd.getBoundary();
      const headers = fd.getHeaders();
      if (!headers["content-type"] || !headers["content-type"].includes(b)) {
        throw new Error("axios/FormData header check failed");
      }
      ax.create({ headers });
    }
  } else if (pkg === "lodash") {
    if (mod.template("hi <%= name %>")({ name: "kibana" }) !== "hi kibana") {
      throw new Error("lodash.template check failed");
    }
  } else if (pkg === "handlebars") {
    if (mod.compile("hi {{name}}")({ name: "kibana" }) !== "hi kibana") {
      throw new Error("handlebars.compile check failed");
    }
  } else if (pkg === "cross-spawn") {
    if (typeof mod.sync !== "function") {
      throw new Error("cross-spawn.sync missing");
    }
  } else if (pkg === "basic-ftp") {
    if (typeof mod.Client !== "function") {
      throw new Error("basic-ftp.Client missing");
    }
  } else if (pkg === "node-forge") {
    if (!mod.md || !mod.md.sha256) throw new Error("node-forge.md.sha256 missing");
  } else if (pkg === "js-yaml") {
    const loadFn = mod.load || mod.safeLoad;
    if (!loadFn || loadFn("a: 1").a !== 1) throw new Error("js-yaml load failed");
  } else if (pkg === "brace-expansion") {
    if (mod("{a,b}").join(",") !== "a,b") throw new Error("brace-expansion failed");
  } else if (pkg === "minimatch") {
    const mm = typeof mod === "function" ? mod : mod.minimatch;
    if (!mm || !mm("foo.js", "*.js")) throw new Error("minimatch failed");
  } else if (pkg === "linkify-it") {
    if (typeof mod !== "function" || !new mod().test("https://example.com")) throw new Error("linkify-it failed");
  } else if (pkg === "markdown-it") {
    if (!new mod().render("hi").includes("<p>hi</p>")) throw new Error("markdown-it failed");
  } else if (pkg === "ws") {
    if (typeof mod !== "function" && typeof mod.WebSocket !== "function") throw new Error("ws missing");
  } else if (pkg === "picomatch") {
    if (!mod("*.js")("a.js")) throw new Error("picomatch failed");
  } else if (pkg === "tar-fs") {
    if (typeof mod.pack !== "function" || typeof mod.extract !== "function") throw new Error("tar-fs missing");
  }
}

const expectedMap = new Map();
if (expectedSpec && expectedSpec !== "none") {
  for (const token of expectedSpec.split(/\s+/).filter(Boolean)) {
    const idx = token.indexOf("=");
    if (idx <= 0 || idx === token.length - 1) {
      console.error("FAIL: invalid EXPECTED_NPM_PATCHES token: " + token);
      process.exit(1);
    }
    const pkg = token.slice(0, idx);
    const ver = token.slice(idx + 1);
    const major = parse(ver)[0];
    if (!expectedMap.has(pkg)) expectedMap.set(pkg, new Map());
    expectedMap.get(pkg).set(major, ver);
  }
}

let failures = 0;
const allPkgs = [...new Set([...TRACKED, ...expectedMap.keys()])];
for (const pkg of allPkgs) {
  const dirs = findPackageDirs(pkg);
  const majorMap = expectedMap.get(pkg);
  if (expectedSpec === "none") {
    if (dirs.length > 0) {
      console.error("FAIL: expected no " + pkg + " packages, found: " + dirs.join(", "));
      failures++;
    }
    continue;
  }
  const seenMajors = new Set();
  for (const dir of dirs) {
    const ver = require(path.join(dir, "package.json")).version;
    const maj = parse(ver)[0];
    seenMajors.add(maj);
    const reason = vulnReason(pkg, ver);
    if (reason) {
      console.error("FAIL: " + dir + " (" + pkg + "@" + ver + ") is affected by " + reason);
      failures++;
      continue;
    }
    const expectedVer = majorMap ? majorMap.get(maj) : null;
    if (expectedVer && cmp(ver, expectedVer) < 0) {
      console.error("FAIL: " + dir + " expected >= " + expectedVer + ", got " + ver);
      failures++;
      continue;
    }
    checkOwnership(dir);
    try {
      smokeTest(pkg, dir);
      console.log("PASS: " + pkg + "@" + ver + " (" + dir + ")");
    } catch (err) {
      console.error("FAIL: smoke test for " + pkg + "@" + ver + " (" + dir + "): " + err.message);
      failures++;
    }
  }
  if (majorMap) {
    for (const [maj, expVer] of majorMap.entries()) {
      if (!seenMajors.has(maj)) {
        console.error("FAIL: expected " + pkg + ">=" + expVer + " (major " + maj + "), but none found under /usr/share/kibana");
        failures++;
      }
    }
  }
}

if (failures > 0) {
  console.error("FAIL: " + failures + " npm CVE check(s) failed");
  process.exit(1);
}
console.log("PASS: all tracked npm CVE checks OK");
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
if ! grep -Fxq -- "${EXPECTED_KIBANA}" <<< "${KIBANA_VER_OUT}"; then
    echo "FAIL: expected kibana version line '${EXPECTED_KIBANA}', got '${KIBANA_VER_OUT}'"
    exit 1
fi
echo "PASS: kibana --version check OK"

docker run --rm --entrypoint "${NODE_BIN}" "${IMAGE_TAG}" -e '
const fs = require("fs");
const taskPath = "/usr/share/kibana/x-pack/plugins/task_manager/server/task.js";
if (!fs.existsSync(taskPath)) {
  console.log("INFO: task_manager server task.js not present; skipping taskDefinitionSchema check");
  process.exit(0);
}
const { taskDefinitionSchema } = require(taskPath);
const joiVer = require("/usr/share/kibana/node_modules/joi/package.json").version;
const res = taskDefinitionSchema.validate({
  type: "x",
  title: "T",
  timeout: "10m",
  createTaskRunner: () => ({}),
});
if (res && res.error) {
  throw res.error;
}
console.log("PASS: taskDefinitionSchema check OK (joi@" + joiVer + ")");
'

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
    LIVE_LOGS="$(docker logs "${CONTAINER_ID}" 2>&1 || true)"
    if grep -Fq "Could not sanitize task definitions" <<< "${LIVE_LOGS}"; then
        echo "FAIL: container log contains 'Could not sanitize task definitions'"
        grep -F -m 10 "Could not sanitize task definitions" <<< "${LIVE_LOGS}"
        exit 1
    fi
    echo "PASS: live container logs contain no task definition sanitization errors"
else
    echo "INFO: Skipping live /api/status smoke test (ELASTICSEARCH_HOSTS is unset)."
fi

echo ""
echo "=== All checks PASSED for ${IMAGE_TAG} ==="
