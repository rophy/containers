ARG KIBANA_VERSION=7.17.29
ARG BUILDER_IMAGE=ubuntu:20.04
ARG NODE_VERSION=20.20.2
ARG BROTLI_VERSION=1.1.1
ARG NODE_BIN_PATH=/usr/share/kibana/node/bin/node
ARG NPM_PATCHES="form-data=4.0.7 axios=1.23.0 lodash=4.18.1 handlebars=4.7.10 cross-spawn=7.1.2 basic-ftp=5.3.1 node-forge=1.6.0 js-yaml=3.15.3 js-yaml=4.3.3 brace-expansion=1.1.22 minimatch=3.1.5 joi=17.13.9 linkify-it=5.0.5 markdown-it=14.5.0 ws=8.23.4 picomatch=2.3.2 tar-fs=3.1.5"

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

FROM builder AS npm-patch-builder

ARG NPM_PATCHES

WORKDIR /tmp/npm-patch-stage
RUN set -eu; \
    mkdir -p /tmp/npm-patch-stage; \
    if [ -n "${NPM_PATCHES}" ]; then \
      export PATH="/build/node/out/Release:${PATH}"; \
      NODE="/build/node/out/Release/node"; \
      NPM="/build/node/deps/npm/bin/npm-cli.js"; \
      for spec in ${NPM_PATCHES}; do \
        case "${spec}" in \
          *=*) \
            pkg="${spec%%=*}"; \
            ver="${spec#*=}"; \
            ;; \
          *) \
            echo "ERROR: invalid NPM_PATCHES entry '${spec}' (expected <pkg>=<ver>)" >&2; \
            exit 1; \
            ;; \
        esac; \
        if [ -z "${pkg}" ] || [ -z "${ver}" ]; then \
          echo "ERROR: invalid NPM_PATCHES entry '${spec}' (empty package or version)" >&2; \
          exit 1; \
        fi; \
        stage_dir="/tmp/npm-patch-stage/${pkg}@${ver}"; \
        echo "=== Staging ${pkg}@${ver} ==="; \
        cd /tmp/npm-patch-stage; \
        mkdir -p "${stage_dir}"; \
        TGZ="$("${NODE}" "${NPM}" pack --silent --fetch-retries=5 --fetch-retry-mintimeout=2000 "${pkg}@${ver}" | tail -n 1)"; \
        tar -xzf "${TGZ}" --strip-components=1 -C "${stage_dir}"; \
        rm -f "${TGZ}"; \
        cd "${stage_dir}"; \
        DEP_DIR="/tmp/npm-deps-work"; \
        rm -rf "${DEP_DIR}"; \
        HAS_DEPS="$("${NODE}" -e " \
          const fs = require('fs'); \
          const p = require('./package.json'); \
          const deps = { ...(p.dependencies || {}) }; \
          for (const k of Object.keys(p.optionalDependencies || {})) delete deps[k]; \
          if (Object.keys(deps).length > 0) { \
            fs.mkdirSync('/tmp/npm-deps-work', { recursive: true }); \
            fs.writeFileSync('/tmp/npm-deps-work/package.json', JSON.stringify({ name: 'deps-stage', private: true, dependencies: deps })); \
            console.log('yes'); \
          } else { \
            console.log('no'); \
          } \
        ")"; \
        if [ "${HAS_DEPS}" = "yes" ]; then \
          cd "${DEP_DIR}"; \
          "${NODE}" "${NPM}" install --omit=dev --omit=optional --no-audit --no-fund --no-package-lock --ignore-scripts --fetch-retries=5 --fetch-retry-mintimeout=2000; \
          mv "${DEP_DIR}/node_modules" "${stage_dir}/node_modules"; \
          rm -rf "${DEP_DIR}"; \
          cd "${stage_dir}"; \
        fi; \
        "${NODE}" -e " \
          const fs = require('fs'); \
          const path = require('path'); \
          const pkg = process.argv[1]; \
          const expected = process.argv[2]; \
          const dir = process.argv[3]; \
          const manifest = require(path.join(dir, 'package.json')); \
          if (manifest.version !== expected) { \
            console.error('Expected ' + pkg + '@' + expected + ', got ' + manifest.version); \
            process.exit(1); \
          } \
          const mod = require(dir); \
          if (pkg === 'form-data') { \
            const src = fs.readFileSync(path.join(dir, 'lib/form_data.js'), 'utf8'); \
            if (src.includes('Math.random') || !src.includes('crypto')) { \
              console.error('FAIL: form_data.js RNG check failed'); \
              process.exit(1); \
            } \
            const f1 = new mod(), f2 = new mod(); \
            if (!f1.getBoundary() || f1.getBoundary() === f2.getBoundary()) { \
              console.error('FAIL: form-data boundary check failed'); \
              process.exit(1); \
            } \
            f1.append('field', 'value'); \
            if (!f1.getBuffer().toString('utf8').includes('value')) { \
              console.error('FAIL: form-data getBuffer check failed'); \
              process.exit(1); \
            } \
          } else if (pkg === 'axios') { \
            const ax = typeof mod.create === 'function' ? mod : mod.default; \
            if (!ax || typeof ax.create !== 'function') { \
              console.error('FAIL: axios.create missing'); \
              process.exit(1); \
            } \
            const nestedFd = path.join(dir, 'node_modules/form-data/package.json'); \
            if (fs.existsSync(nestedFd)) { \
              const fdVer = require(nestedFd).version; \
              const p = fdVer.split('-')[0].split('.').map(n => parseInt(n, 10) || 0); \
              if ((p[0] === 4 && p[1] === 0 && p[2] < 4) || (p[0] === 3 && p[1] === 0 && p[2] < 4) || (p[0] === 2 && (p[1] < 5 || (p[1] === 5 && p[2] < 4)))) { \
                console.error('FAIL: axios pulled vulnerable nested form-data@' + fdVer); \
                process.exit(1); \
              } \
              console.log('  nested form-data@' + fdVer + ' OK'); \
            } \
          } else if (pkg === 'lodash') { \
            if (mod.template('hi <%= name %>')({ name: 'kibana' }) !== 'hi kibana') throw new Error('lodash.template failed'); \
          } else if (pkg === 'handlebars') { \
            if (mod.compile('hi {{name}}')({ name: 'kibana' }) !== 'hi kibana') throw new Error('handlebars.compile failed'); \
          } else if (pkg === 'cross-spawn') { \
            if (typeof mod.sync !== 'function') throw new Error('cross-spawn.sync missing'); \
          } else if (pkg === 'basic-ftp') { \
            if (typeof mod.Client !== 'function') throw new Error('basic-ftp.Client missing'); \
          } else if (pkg === 'node-forge') { \
            if (!mod.md || !mod.md.sha256) throw new Error('node-forge.md.sha256 missing'); \
          } else if (pkg === 'js-yaml') { \
            const loadFn = mod.load || mod.safeLoad; \
            if (!loadFn || loadFn('a: 1').a !== 1) throw new Error('js-yaml load failed'); \
          } else if (pkg === 'brace-expansion') { \
            if (mod('{a,b}').join(',') !== 'a,b') throw new Error('brace-expansion failed'); \
          } else if (pkg === 'minimatch') { \
            const mm = typeof mod === 'function' ? mod : mod.minimatch; \
            if (!mm || !mm('foo.js', '*.js')) throw new Error('minimatch failed'); \
          } else if (pkg === 'joi') { \
            if (mod.string().validate('ok').error) throw new Error('joi.string failed'); \
          } else if (pkg === 'linkify-it') { \
            if (typeof mod !== 'function' || !new mod().test('https://example.com')) throw new Error('linkify-it failed'); \
          } else if (pkg === 'markdown-it') { \
            if (!new mod().render('hi').includes('<p>hi</p>')) throw new Error('markdown-it failed'); \
          } else if (pkg === 'ws') { \
            if (typeof mod !== 'function' && typeof mod.WebSocket !== 'function') throw new Error('ws missing'); \
          } else if (pkg === 'picomatch') { \
            if (!mod('*.js')('a.js')) throw new Error('picomatch failed'); \
          } else if (pkg === 'tar-fs') { \
            if (typeof mod.pack !== 'function' || typeof mod.extract !== 'function') throw new Error('tar-fs missing'); \
          } \
          console.log('Verified staged ' + pkg + '@' + manifest.version); \
        " "${pkg}" "${ver}" "${stage_dir}"; \
      done; \
    fi

FROM docker.elastic.co/kibana/kibana:${KIBANA_VERSION}

ARG KIBANA_VERSION
ARG NODE_VERSION
ARG BROTLI_VERSION
ARG NODE_BIN_PATH=/usr/share/kibana/node/bin/node
ARG NPM_PATCHES

LABEL org.opencontainers.image.title="Kibana ${KIBANA_VERSION} (Node ${NODE_VERSION}, Brotli ${BROTLI_VERSION}, npm CVE patched)" \
      org.opencontainers.image.description="Kibana ${KIBANA_VERSION} with Node.js ${NODE_VERSION} (Google Brotli ${BROTLI_VERSION}) and patched npm packages (${NPM_PATCHES:-unchanged})" \
      com.elastic.kibana.version="${KIBANA_VERSION}" \
      org.nodejs.version="${NODE_VERSION}" \
      org.brotli.version="${BROTLI_VERSION}" \
      org.npmjs.patched.packages="${NPM_PATCHES}"

COPY --from=builder --chown=kibana:root --chmod=755 /build/node/out/Release/node ${NODE_BIN_PATH}

USER root
RUN --mount=from=npm-patch-builder,source=/tmp/npm-patch-stage,target=/mnt/npm-patches \
    set -eu; \
    "${NODE_BIN_PATH}" -e " \
      const fs = require('fs'); \
      const path = require('path'); \
      const { execFileSync } = require('child_process'); \
      const nodeVer = process.argv[1]; \
      const patchSpec = (process.argv[2] || '').trim(); \
      const kibanaPkgPath = '/usr/share/kibana/package.json'; \
      const kibanaPkg = JSON.parse(fs.readFileSync(kibanaPkgPath, 'utf8')); \
      if (kibanaPkg.engines && kibanaPkg.engines.node !== nodeVer) { \
        const prev = kibanaPkg.engines.node; \
        kibanaPkg.engines.node = nodeVer; \
        fs.writeFileSync(kibanaPkgPath, JSON.stringify(kibanaPkg, null, 2) + '\n'); \
        console.log('Updated ' + kibanaPkgPath + ' engines.node: ' + prev + ' -> ' + nodeVer); \
      } \
      execFileSync('chown', ['kibana:root', kibanaPkgPath]); \
      const parse = v => String(v).split('-')[0].split('.').map(n => parseInt(n, 10) || 0); \
      const cmp = (a, b) => { \
        const pa = parse(a), pb = parse(b); \
        for (let i = 0; i < 3; i++) { if (pa[i] !== pb[i]) return pa[i] < pb[i] ? -1 : 1; } \
        return 0; \
      }; \
      if (patchSpec) { \
        for (const spec of patchSpec.split(/\s+/).filter(Boolean)) { \
          const eq = spec.indexOf('='); \
          if (eq <= 0 || eq === spec.length - 1) { \
            console.error('ERROR: invalid NPM_PATCHES entry: ' + spec); \
            process.exit(1); \
          } \
          const pkg = spec.slice(0, eq); \
          const ver = spec.slice(eq + 1); \
          const targetMajor = parse(ver)[0]; \
          const out = execFileSync('find', ['/usr/share/kibana', '-type', 'f', '-path', '*/node_modules/' + pkg + '/package.json'], { encoding: 'utf8' }).trim(); \
          const dirs = out ? out.split('\n').filter(Boolean).map(f => path.dirname(f)).sort() : []; \
          let matched = 0; \
          for (const dir of dirs) { \
            const pj = path.join(dir, 'package.json'); \
            if (!fs.existsSync(pj)) continue; \
            const currVer = JSON.parse(fs.readFileSync(pj, 'utf8')).version; \
            if (parse(currVer)[0] !== targetMajor) continue; \
            matched++; \
            if (cmp(currVer, ver) >= 0) { \
              console.log('Keeping ' + dir + ': ' + currVer + ' (>= ' + ver + ')'); \
              continue; \
            } \
            const src = '/mnt/npm-patches/' + pkg + '@' + ver; \
            fs.rmSync(dir, { recursive: true, force: true }); \
            execFileSync('cp', ['-r', src, dir]); \
            execFileSync('chown', ['-R', 'kibana:root', dir]); \
            execFileSync('chmod', ['-R', 'u=rwX,g=rwX,o=rX', dir]); \
            console.log('Patched ' + dir + ': ' + currVer + ' -> ' + ver); \
          } \
          if (matched === 0) { \
            console.error('ERROR: ' + pkg + '=' + ver + ' requested, but no major-' + targetMajor + ' node_modules/' + pkg + ' found under /usr/share/kibana'); \
            process.exit(1); \
          } \
        } \
      } \
    " "${NODE_VERSION}" "${NPM_PATCHES}"

USER kibana
