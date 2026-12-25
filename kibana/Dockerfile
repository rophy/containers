ARG KIBANA_VERSION=7.17.29
ARG BUILDER_IMAGE=ubuntu:20.04
ARG NODE_VERSION=20.19.2
ARG BROTLI_VERSION=1.1.1
ARG NODE_BIN_PATH=/usr/share/kibana/node/bin/node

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

FROM docker.elastic.co/kibana/kibana:${KIBANA_VERSION}

ARG KIBANA_VERSION
ARG NODE_VERSION
ARG BROTLI_VERSION
ARG NODE_BIN_PATH=/usr/share/kibana/node/bin/node

LABEL org.opencontainers.image.title="Kibana ${KIBANA_VERSION} (CVE-2026-111497 Brotli patched)" \
      org.opencontainers.image.description="Kibana ${KIBANA_VERSION} with Node.js ${NODE_VERSION} rebuilt against Google Brotli ${BROTLI_VERSION} to remediate CVE-2026-111497" \
      com.elastic.kibana.version="${KIBANA_VERSION}" \
      org.nodejs.version="${NODE_VERSION}" \
      org.brotli.version="${BROTLI_VERSION}"

COPY --from=builder --chown=kibana:root --chmod=755 /build/node/out/Release/node ${NODE_BIN_PATH}

USER kibana
