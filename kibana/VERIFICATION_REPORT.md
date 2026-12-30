# Kibana — CVE 修補驗證報告與多版本處置矩陣

本文件記錄自訂 Kibana 映像檔針對 **Node.js / Brotli** 與 **npm 相依套件**弱點之建置參數、多版本基線盤點、驗證輸出與弱點掃描器豁免說明。

---

## 1. 修補範圍總覽（針對 `ghcr.io/rophy/containers/kibana:20261229-021782b` 盤點）

| 元件 | 類型 | 對應 CVE | 修補前 | 修補後 | 狀態 |
| --- | --- | --- | --- | --- | --- |
| **Node.js** | Runtime | `CVE-2025-55130` | `20.19.2` | **`20.20.2`**（同步更新 `package.json` `engines.node`，ABI 維持 `115`） | 已修補 |
| **Brotli (Node 內建)** | Runtime | `CVE-2026-111497` | `1.1.0`（官方基底） | **`1.1.1`**（由 `builder` 階段靜態編入 Node.js） | 已修補 |
| **`libbrotli1` (OS 層)** | apt | `CVE-2026-111497` | `1.0.7-6ubuntu0.1` | 保留（僅供 `libcurl4` / `curl` 使用，Node.js 未動態連結） | 豁免說明（見 §5.2） |
| **`form-data`** | npm | `CVE-2025-7783`（含 `4.0.6` / `4.0.7` CRLF 修正） | `4.0.0`（官方基底） | **`4.0.7`**（隔離相依於 `form-data/node_modules/`） | 已修補 |
| **`axios`** | npm | `CVE-2025-62718`, `CVE-2026-42043`, `CVE-2026-42044`, `CVE-2026-42264` | `1.8.3` | **`1.23.0`**（隔離相依；內含 `form-data@4.0.7`） | 已修補 |
| **`lodash`** | npm | `CVE-2026-4800` | `4.17.21` | **`4.18.1`**（零相依） | 已修補 |
| **`handlebars`** | npm | `CVE-2026-106445`, `CVE-2026-106446` | `4.7.7` | **`4.7.10`**（`--omit=dev --omit=optional`，略過 `uglify-js`） | 已修補 |
| **`cross-spawn`** | npm | `CVE-2026-137199` | `7.0.6` | **`7.1.2`**（鎖在 `7.x` 以相容 Node 20；`8.0.0` 需 Node `>=22.13`） | 已修補 |
| **`basic-ftp`** | npm | `CVE-2026-27699`（另涵蓋 `CVE-2026-39983`） | `5.0.3` | **`5.3.1`**（零相依；鎖在 `5.x` 同 major 最新） | 已修補 |

### 預設產出摘要（`7.17.29` 收斂目標）

| 項目 | 數值 |
| --- | --- |
| 驗證時間 | `2026-12-30T16:07:58+08:00`（`2026-12-30T08:07:58Z`） |
| 目標映像檔（本地建置） | `kibana:7.17.29-node-20.20.2-brotli-1.1.1-patched` |
| CI 推送命名規則（GHCR） | `ghcr.io/<owner>/containers/kibana:YYYYMMDD-<sha>`（依 `.github/workflows/container-build.yaml`） |
| 基底映像檔 | `docker.elastic.co/kibana/kibana:7.17.29` |
| 基底映像檔 Digest | `docker.elastic.co/kibana/kibana@sha256:7260d867c2513154817d1709bdb17e8bc6bfe5e00c85e10556d2be0f71309bcf` |
| 目標架構 / 作業系統 | `linux/amd64`（Ubuntu 20.04.6 LTS `focal`） |
| 建置環境（Builder Stage） | `ubuntu:20.04` + 原生 `gcc-10` / `g++-10`（glibc `2.31`） |
| Node.js 原始碼版本 | `v20.20.2`（`node-v20.20.2.tar.xz`，SHA256 `7aeeacdb858299e09a3e0510d4bb8b266923894a9e3ac0058ba89d4ecf4a4cca`，建置時以 `SHASUMS256.txt` 驗證） |
| 修補 Brotli 版本 | Google Brotli `v1.1.1`（僅替換 `deps/brotli/c`，保留 Node.js `deps/brotli/brotli.gyp`） |
| 本地快速驗證說明 | 本地以官方 `node-v20.20.2-linux-x64.tar.xz`（內含 Brotli `1.1.0`）搭配正式 `kibana/Dockerfile` 之 `npm-patch-builder` 與 final stage 逐字驗證（`kibana:7.17.29-node-20.20.2-fast-verify`，`sha256:c9f25d60f8738b753bdf14c9a9dc86c959a456d3213afe5423835883138644e3`，`1.57GB`）；完整 `Node 20.20.2 + Brotli 1.1.1` 原始碼編譯由 `kibana/Dockerfile` 與上游 CI 執行。 |
| 預設執行使用者 | `kibana`（`uid=1000(kibana) gid=1000(kibana) groups=1000(kibana),0(root)`） |
| 建置用 Ubuntu Mirror | `http://free.nchc.org.tw/ubuntu`（可透過 `UBUNTU_MIRROR` 覆寫；本地快速驗證使用 `http://ubuntu.cs.nycu.edu.tw/ubuntu` + `--network=host`） |

---

## 2. 多版本基線盤點與雙軌處置矩陣

透過 `./kibana/build.sh --dry-run <KIBANA_VERSION>` 實際檢視各官方基底映像檔後之實測結果：

| 目標版本 | Node Binary 路徑 | Node 修補 | Brotli 修補 | 自動偵測之 npm 套件 → 修補目標 |
| --- | --- | --- | --- | --- |
| **`8.19.9`** | —（Track A） | 官方升至 **`8.19.26`** | 官方已修補 | 升級後依 §3.1 指令另案檢核 |
| **`8.18.2`** | `/usr/share/kibana/node/glibc-217/bin/node` | `20.18.2` → `20.20.2` | `1.1.0` → `1.1.1` | `form-data=4.0.0→4.0.7`, `axios=1.8.3→1.23.0`, `lodash=4.17.21→4.18.1`, `handlebars=4.7.8→4.7.10`, `cross-spawn=7.0.6→7.1.2`, `basic-ftp=5.0.3→5.3.1` |
| **`7.17.29`** | `/usr/share/kibana/node/bin/node` | `20.19.2` → `20.20.2` | `1.1.0` → `1.1.1` | `form-data=4.0.0→4.0.7`, `axios=1.8.3→1.23.0`, `lodash=4.17.21→4.18.1`, `handlebars=4.7.7→4.7.10`, `cross-spawn=7.0.6→7.1.2`, `basic-ftp=5.0.3→5.3.1` |
| **`7.17.26`** | `/usr/share/kibana/node/bin/node` | `20.15.1` → `20.20.2` | `1.1.0` → `1.1.1` | `form-data=4.0.0→4.0.7`, `axios=1.7.4→1.23.0`, `lodash=4.17.21→4.18.1`, `handlebars=4.7.7→4.7.10`, `cross-spawn=7.0.3→7.1.2`, `basic-ftp=5.0.3→5.3.1` |
| **`7.17.1`** | `/usr/share/kibana/node/bin/node` | `16.13.2`（維持） | `1.0.9` → `1.0.10` | `axios=0.21.1→0.36.0`, `lodash=4.17.21→4.18.1`, `handlebars=4.7.7→4.7.10`, `cross-spawn=7.0.3→7.1.2`（無 `form-data` / `basic-ftp`） |

### 關鍵實測發現

1. **無原生 `.node` Addon 風險**：經掃描 `ghcr.io/rophy/containers/kibana:20261229-021782b` 的 `/usr/share/kibana`，未發現任何 `.node` native addon；Node.js `20.19.2` 與 `20.20.2` 皆為 ABI `modules: 115`，且同步更新 `/usr/share/kibana/package.json` 的 `engines.node` 後可通過 `node_version_validator.js` 啟動檢查。
2. **相依套件隔離策略**：`npm-patch-builder` 階段對每個 `NPM_PATCHES` 套件以 `npm install --omit=dev --omit=optional --no-audit --no-fund --no-package-lock --ignore-scripts` 隔離安裝於各自的 `<pkg>/node_modules/` 並清理空的 `@scope` 目錄，不動其他 Kibana 套件。實測 `axios@1.23.0` 內含 `form-data@4.0.7`（無 `hashery` 等需 Node 22 之套件被實際安裝）。
3. **跨 major 防護與防降版**：`build.sh` 與 `Dockerfile` 皆拒絕跨 major 替換；若映像檔內已存在同 major 較新版本（如巢狀 `axios/node_modules/form-data@4.0.7`），`Dockerfile` 會輸出 `Keeping ...` 並保留不降版。

---

## 3. 操作指令

### 3.1 Track A（官方 `8.19.26` 升級檢核）

依 Elastic 升級順序**先滾動升級 Elasticsearch 至 `8.19.26`，再升級 Kibana 至 `8.19.26`**，完成後執行：

```bash
docker run --rm --entrypoint /bin/bash docker.elastic.co/kibana/kibana:8.19.26 -c '
  NODE_BIN=/usr/share/kibana/node/glibc-217/bin/node
  [ -x "$NODE_BIN" ] || NODE_BIN=/usr/share/kibana/node/bin/node
  "$NODE_BIN" -e "
    const fs = require(\"fs\");
    const pkgs = [\"form-data\", \"axios\", \"lodash\", \"handlebars\", \"cross-spawn\", \"basic-ftp\"];
    const versions = {};
    for (const p of pkgs) {
      const f = \"/usr/share/kibana/node_modules/\" + p + \"/package.json\";
      versions[p] = fs.existsSync(f) ? require(f).version : \"not installed\";
    }
    console.log({ node: process.versions.node, brotli: process.versions.brotli, versions });
  "
'
```

### 3.2 Track B（參數化自動偵測建置與驗證）

```bash
# 僅盤點並檢視將帶入 docker build 的參數（不實際編譯）
./kibana/build.sh --dry-run <KIBANA_VERSION>

# 實際建置（預設 tag 為 kibana:<KIBANA_VERSION>-node-<NODE_VERSION>-brotli-<BROTLI_VERSION>-patched）
./kibana/build.sh <KIBANA_VERSION>

# 驗證（自動讀取 image labels 預期版本，也可顯式傳入）
./kibana/verify.sh kibana:<KIBANA_VERSION>-node-<NODE_VERSION>-brotli-<BROTLI_VERSION>-patched
```

---

## 4. 驗證輸出

### 4.1 快速驗證映像檔（`kibana:7.17.29-node-20.20.2-fast-verify`，允許 prebuilt Brotli `1.1.0`）

```text
=== Verifying kibana:7.17.29-node-20.20.2-fast-verify ===
Expected: Kibana=7.17.29, Node=20.20.2, Brotli=1.1.0, npm-patches=form-data=4.0.7 axios=1.23.0 lodash=4.18.1 handlebars=4.7.10 cross-spawn=7.1.2 basic-ftp=5.3.1
Node binary: /usr/share/kibana/node/bin/node

--- [1/6] Node, Brotli & engines.node version check ---
{
  node: '20.20.2',
  brotli: '1.1.0',
  arch: 'x64',
  modules: '115',
  v8: '11.3.244.8-node.38',
  openssl: '3.0.19',
  icu: '78.2'
}
PASS: node, brotli & engines.node check OK

--- [2/6] Dynamic linking & zlib Brotli functional check ---
	linux-vdso.so.1 (0x0000746faee9a000)
	libdl.so.2 => /lib/x86_64-linux-gnu/libdl.so.2 (0x0000746faee89000)
	libstdc++.so.6 => /lib/x86_64-linux-gnu/libstdc++.so.6 (0x0000746faeca7000)
	libm.so.6 => /lib/x86_64-linux-gnu/libm.so.6 (0x0000746faeb58000)
	libgcc_s.so.1 => /lib/x86_64-linux-gnu/libgcc_s.so.1 (0x0000746faeb3d000)
	libpthread.so.0 => /lib/x86_64-linux-gnu/libpthread.so.0 (0x0000746faeb1a000)
	libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x0000746fae928000)
	/lib64/ld-linux-x86-64.so.2 (0x0000746faee9c000)
PASS: ldd check OK (no missing libraries)
zlib brotli OK

--- [3/6] npm CVE remediation & functional check ---
PASS: form-data@4.0.7 (/usr/share/kibana/node_modules/axios/node_modules/form-data)
PASS: form-data@4.0.7 (/usr/share/kibana/node_modules/form-data)
PASS: axios@1.23.0 (/usr/share/kibana/node_modules/axios)
PASS: lodash@4.18.1 (/usr/share/kibana/node_modules/lodash)
PASS: handlebars@4.7.10 (/usr/share/kibana/node_modules/handlebars)
PASS: cross-spawn@7.1.2 (/usr/share/kibana/node_modules/cross-spawn)
PASS: basic-ftp@5.3.1 (/usr/share/kibana/node_modules/basic-ftp)
PASS: all tracked npm CVE checks OK

--- [4/6] File permissions, ownership & runtime user check ---
Default container user: kibana
-rwxr-xr-x 1 kibana root 98932688 Dec 30 08:06 /usr/share/kibana/node/bin/node
stat: -rwxr-xr-x kibana:root
PASS: permissions, ownership & user check OK

--- [5/6] Build toolchain absence check ---
PASS: no build tools found in final image

--- [6/6] Kibana compatibility smoke test ---
PASS: node_version_validator.js exited 0
kibana --version: Kibana is currently running with legacy OpenSSL providers enabled! For details and instructions on how to disable see https://www.elastic.co/guide/en/kibana/7.17/production.html#openssl-legacy-provider
7.17.29
PASS: kibana --version check OK
INFO: Skipping live /api/status smoke test (ELASTICSEARCH_HOSTS is unset).

=== All checks PASSED for kibana:7.17.29-node-20.20.2-fast-verify ===
```

### 4.2 負向驗證摘要

- 對 `ghcr.io/rophy/containers/kibana:20261229-021782b` 直接執行 `./kibana/verify.sh`：如預期於啟動檢查失敗（`exit 1`）：`FAIL: Node.js 20.19.2 is affected by CVE-2025-55130 (fixed in 20.20.0+)`。
- 略過 Node 版本檢查對 `ghcr.io/rophy/containers/kibana:20261229-021782b` 執行 `[3/6]`：正確攔截 5 個受影響 npm 套件（`axios@1.8.3`、`lodash@4.17.21`、`handlebars@4.7.7`、`cross-spawn@7.0.6`、`basic-ftp@5.0.3`；`form-data@4.0.7` 通過）。
- 對 `kibana:7.17.29-node-20.20.2-fast-verify`（prebuilt Brotli `1.1.0`）直接執行 `./kibana/verify.sh`：如預期失敗（`exit 1`）：`FAIL: expected brotli 1.1.1, got 1.1.0`。
- 對 `KIBANA_VERSION=7.17.1` 帶入預設 `NPM_PATCHES` 建置：如預期失敗（`exit 1`）：`ERROR: form-data=4.0.7 requested, but no node_modules/form-data found under /usr/share/kibana`。

---

## 5. 弱點掃描器豁免 / False Positive 說明

### 5.1 會自動解除通報的項目（不需豁免）

- **`CVE-2025-55130`（Node.js）**：正式映像檔 binary 與 `package.json` `engines.node` 皆為 **`20.20.2`**（高於修補版 `20.20.0`）。
- **`CVE-2025-7783`（`form-data@4.0.7`）**
- **`CVE-2025-62718` / `CVE-2026-42043` / `CVE-2026-42044` / `CVE-2026-42264`（`axios@1.23.0`）**
- **`CVE-2026-4800`（`lodash@4.18.1`）**
- **`CVE-2026-106445` / `CVE-2026-106446`（`handlebars@4.7.10`）**
- **`CVE-2026-137199`（`cross-spawn@7.1.2`）**
- **`CVE-2026-27699`（`basic-ftp@5.3.1`）**

以上 npm 套件的 `package.json` 版本皆直接更新，弱點掃描器（Trivy / Grype / Nessus）會自動解除通報。

### 5.2 仍可能誤報或需獨立豁免的項目（`CVE-2026-111497`）

- **Kibana 版本字串**（`7.17.29`）：位於官方修補線（`8.19.24+`）之外，掃描器無法單從 Kibana 版本得知 Node.js 靜態連結的 Brotli 已換為 `1.1.1`。
- **OS 層 `libbrotli1`（`1.0.7-6ubuntu0.1`）**：Ubuntu 20.04 映像檔內建此套件（僅被 `libcurl4` / `curl` 動態連結，保留以維持容器內 `curl` healthcheck 可用）。經 `ldd /usr/share/kibana/node/bin/node` 確認，**Node.js binary 完全未動態連結系統 `libbrotli1`**。若掃描器額外通報 OS 層 `libbrotli1`，請列為獨立豁免項目評估。

### 5.3 稽核人員獨立驗證指令

```bash
docker run --rm --entrypoint /usr/share/kibana/node/bin/node \
  <IMAGE_TAG> \
  -e "
    const pkgs = ['form-data', 'axios', 'lodash', 'handlebars', 'cross-spawn', 'basic-ftp'];
    const npmVersions = Object.fromEntries(pkgs.map(p => [p, require('/usr/share/kibana/node_modules/' + p + '/package.json').version]));
    console.log({ node: process.versions.node, brotli: process.versions.brotli, npmVersions });
  "
```

預期輸出：

```text
{
  node: '20.20.2',
  brotli: '1.1.1',
  npmVersions: {
    'form-data': '4.0.7',
    axios: '1.23.0',
    lodash: '4.18.1',
    handlebars: '4.7.10',
    'cross-spawn': '7.1.2',
    'basic-ftp': '5.3.1'
  }
}
```

---

## 6. 維運加固與長期規劃

- **ES → Kibana 升級順序**：無論 7.x 收斂至 `7.17.29` 或 8.x 升級至 `8.19.26`，皆須先滾動升級 Elasticsearch 再升級 Kibana。
- **Kibana 設定加固**：建議於 `kibana.yml` 設定 `xpack.actions.allowedHosts` 限制 Outbound Connector 連線目標，並維持 `xpack.actions.ssl.verificationMode: full`。
- **長期規劃**：Kibana 7.17.29 已於 2026-01-15 EOL，本映像檔針對上述 CVE 提供緩解；仍建議規劃跨版升級至官方持續支援之 Kibana 8.19.26+ 或 9.x。
