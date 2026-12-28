ARG KIBANA_VERSION=7.17.29
ARG BUILDER_IMAGE=ubuntu:20.04
ARG NODE_VERSION=20.19.2
ARG BROTLI_VERSION=1.1.1
ARG NODE_BIN_PATH=/usr/share/kibana/node/bin/node
ARG FORM_DATA_VERSION=4.0.7

FROM ${BUILDER_IMAGE} AS builder

ARG NODE_VERSION
ARG BROTLI_VERSION
ARG BUILD_JOBS=""
ARG UBUNTU_MIRROR=http://free.nchc.org.tw/ubuntu

ENV DEBIAN_FRONTEND=noninteractive

RUN sed -i -E "s#https?://(archive|security)\.ubuntu\.com/ubuntu#${UBUNTU_MIRROR}#g" /etc/apt/sources.list \
    && apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=20 update \
    && apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=20 install -y --no-install-recommends \
        ca-certificates \
        curl \
        gcc-10 \
        g++-10 \
        make \
        pkg-config \
        python3 \
        python3-distutils \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build

# Download Node.js source matching Kibana's exact bundled version and verify SHA256
RUN curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}.tar.xz" -o "node-v${NODE_VERSION}.tar.xz" \
    && curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt" -o SHASUMS256.txt \
    && grep "  node-v${NODE_VERSION}.tar.xz\$" SHASUMS256.txt | sha256sum -c - \
    && tar -xJf "node-v${NODE_VERSION}.tar.xz" \
    && mv "node-v${NODE_VERSION}" node \
    && rm -f "node-v${NODE_VERSION}.tar.xz" SHASUMS256.txt

# Replace deps/brotli/c with patched Google Brotli while preserving Node's deps/brotli/brotli.gyp
RUN curl -fsSL "https://github.com/google/brotli/archive/refs/tags/v${BROTLI_VERSION}.tar.gz" -o brotli.tar.gz \
    && tar -xzf brotli.tar.gz \
    && rm -rf /build/node/deps/brotli/c \
    && cp -a "/build/brotli-${BROTLI_VERSION}/c" /build/node/deps/brotli/c \
    && rm -rf brotli.tar.gz "/build/brotli-${BROTLI_VERSION}"

WORKDIR /build/node

# Compile Release node binary using Ubuntu 20.04's gcc-10/g++-10 for 100% glibc/libstdc++ ABI compatibility.
# Cap parallel jobs based on available RAM (~1.8GB per C++ compile job) unless BUILD_JOBS is explicitly set.
RUN CC=gcc-10 CXX=g++-10 ./configure --with-intl=full-icu \
    && CPUS="$(nproc)" \
    && MEM_MB="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)" \
    && for f in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do \
         if [ -r "$f" ]; then \
           MEM_MB="$(awk -v host="${MEM_MB}" '{ if ($1 ~ /^[0-9]+$/) { mb = int($1 / 1048576); if (mb > 0 && mb < host) host = mb } } END { print host }' "$f")"; \
         fi; \
       done \
    && MAX_MEM_JOBS="$(( MEM_MB / 1800 ))" \
    && if [ "${MAX_MEM_JOBS}" -lt 1 ]; then MAX_MEM_JOBS=1; fi \
    && if [ -n "${BUILD_JOBS}" ]; then JOBS="${BUILD_JOBS}"; \
       elif [ "${CPUS}" -lt "${MAX_MEM_JOBS}" ]; then JOBS="${CPUS}"; \
       else JOBS="${MAX_MEM_JOBS}"; fi \
    && echo "Building Node.js v${NODE_VERSION} with Brotli v${BROTLI_VERSION} using -j${JOBS} (CPUs=${CPUS}, MemMB=${MEM_MB})" \
    && make -j"${JOBS}" BUILDTYPE=Release \
    && ./out/Release/node -e "if (process.versions.node !== '${NODE_VERSION}' || process.versions.brotli !== '${BROTLI_VERSION}') { console.error(process.versions); process.exit(1); }"

FROM builder AS form-data-builder

ARG FORM_DATA_VERSION

WORKDIR /tmp/form-data-stage
RUN set -eu; \
    if [ -n "${FORM_DATA_VERSION}" ]; then \
      export PATH="/build/node/out/Release:${PATH}"; \
      NODE="/build/node/out/Release/node"; \
      NPM="/build/node/deps/npm/bin/npm-cli.js"; \
      mkdir -p /tmp/form-data-stage/form-data; \
      "${NODE}" "${NPM}" pack --silent --fetch-retries=5 --fetch-retry-mintimeout=2000 "form-data@${FORM_DATA_VERSION}"; \
      tar -xzf "form-data-${FORM_DATA_VERSION}.tgz" --strip-components=1 -C /tmp/form-data-stage/form-data; \
      rm -f "form-data-${FORM_DATA_VERSION}.tgz"; \
      cd /tmp/form-data-stage/form-data; \
      "${NODE}" "${NPM}" install --omit=dev --no-audit --no-fund --no-package-lock --ignore-scripts --fetch-retries=5 --fetch-retry-mintimeout=2000; \
      "${NODE}" -e " \
        const fs = require('fs'); \
        const FormData = require('/tmp/form-data-stage/form-data'); \
        const pkg = require('/tmp/form-data-stage/form-data/package.json'); \
        if (pkg.version !== '${FORM_DATA_VERSION}') { \
          console.error('Expected form-data ' + '${FORM_DATA_VERSION}' + ', got ' + pkg.version); \
          process.exit(1); \
        } \
        const src = fs.readFileSync('/tmp/form-data-stage/form-data/lib/form_data.js', 'utf8'); \
        if (src.includes('Math.random')) { \
          console.error('FAIL: form_data.js still contains Math.random'); \
          process.exit(1); \
        } \
        const f1 = new FormData(); \
        const f2 = new FormData(); \
        if (!f1.getBoundary() || f1.getBoundary() === f2.getBoundary()) { \
          console.error('FAIL: form-data boundary check failed'); \
          process.exit(1); \
        } \
        f1.append('field', 'value'); \
        if (!f1.getBuffer().toString('utf8').includes('value')) { \
          console.error('FAIL: form-data getBuffer check failed'); \
          process.exit(1); \
        } \
        console.log('Verified staged form-data@' + pkg.version + ' boundary=' + f1.getBoundary()); \
      "; \
    else \
      mkdir -p /tmp/form-data-stage; \
    fi

FROM docker.elastic.co/kibana/kibana:${KIBANA_VERSION}

ARG KIBANA_VERSION
ARG NODE_VERSION
ARG BROTLI_VERSION
ARG NODE_BIN_PATH=/usr/share/kibana/node/bin/node
ARG FORM_DATA_VERSION

LABEL org.opencontainers.image.title="Kibana ${KIBANA_VERSION} (CVE-2026-111497 / CVE-2025-7783 patched)" \
      org.opencontainers.image.description="Kibana ${KIBANA_VERSION} with Node.js ${NODE_VERSION} (Google Brotli ${BROTLI_VERSION}, CVE-2026-111497); form-data=${FORM_DATA_VERSION:-unchanged} (CVE-2025-7783)" \
      com.elastic.kibana.version="${KIBANA_VERSION}" \
      org.nodejs.version="${NODE_VERSION}" \
      org.brotli.version="${BROTLI_VERSION}" \
      org.npmjs.form-data.version="${FORM_DATA_VERSION}"

COPY --from=builder --chown=kibana:root --chmod=755 /build/node/out/Release/node ${NODE_BIN_PATH}

USER root
RUN --mount=from=form-data-builder,source=/tmp/form-data-stage,target=/mnt/form-data \
    set -eu; \
    if [ -n "${FORM_DATA_VERSION}" ]; then \
      TARGET_MAJOR="${FORM_DATA_VERSION%%.*}"; \
      DIRS="$(find /usr/share/kibana -type d -path '*/node_modules/form-data' -prune -print)"; \
      if [ -z "${DIRS}" ]; then \
        echo "ERROR: FORM_DATA_VERSION=${FORM_DATA_VERSION} requested, but no node_modules/form-data found under /usr/share/kibana (set FORM_DATA_VERSION=\"\" to skip)" >&2; \
        exit 1; \
      fi; \
      printf '%s\n' "${DIRS}" | while IFS= read -r dir; do \
        [ -n "${dir}" ] || continue; \
        CURR_VER="$("${NODE_BIN_PATH}" -p "require('${dir}/package.json').version")"; \
        CURR_MAJOR="${CURR_VER%%.*}"; \
        if [ "${CURR_MAJOR}" != "${TARGET_MAJOR}" ]; then \
          echo "ERROR: refusing to replace ${dir} (${CURR_VER}) with incompatible major version ${FORM_DATA_VERSION}" >&2; \
          exit 1; \
        fi; \
        CMP="$("${NODE_BIN_PATH}" -e " \
          const parse = v => v.split('-')[0].split('.').map(n => parseInt(n, 10) || 0); \
          const a = parse(process.argv[1]), b = parse(process.argv[2]); \
          for (let i = 0; i < 3; i++) { if (a[i] !== b[i]) { console.log(a[i] < b[i] ? -1 : 1); process.exit(0); } } \
          console.log(0); \
        " "${CURR_VER}" "${FORM_DATA_VERSION}")"; \
        if [ "${CMP}" -ge 0 ]; then \
          echo "Keeping ${dir}: ${CURR_VER} (>= ${FORM_DATA_VERSION})"; \
          continue; \
        fi; \
        rm -rf "${dir}"; \
        cp -r /mnt/form-data/form-data "${dir}"; \
        chown -R kibana:root "${dir}"; \
        chmod -R u=rwX,g=rwX,o=rX "${dir}"; \
        echo "Patched ${dir}: ${CURR_VER} -> ${FORM_DATA_VERSION}"; \
      done; \
    fi

USER kibana
