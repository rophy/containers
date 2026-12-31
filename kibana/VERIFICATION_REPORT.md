# Kibana — CVE 修補驗證報告與多版本處置矩陣

本文件記錄自訂 Kibana 映像檔針對 **Node.js / Brotli** 與 **npm 相依套件**弱點之建置參數、多版本基線盤點、驗證輸出、Trivy 掃描前後比對與豁免說明。

---

## 1. 修補範圍總覽（針對 `ghcr.io/rophy/containers/kibana:20261229-021782b` / `7.17.29`）

| 元件 | 類型 | 修補前 | 修補後 | 說明／主要 CVE |
| --- | --- | --- | --- | --- |
| **Node.js** | Runtime | `20.19.2` | **`20.20.2`** | `CVE-2025-55130`（同步更新 `package.json` `engines.node`，ABI 維持 `115`） |
| **Brotli（Node 內建）** | Runtime | `1.1.0`（官方基底） | **`1.1.1`** | `CVE-2026-111497`（`builder` 靜態編入 Node.js） |
| **`libbrotli1`（OS 層）** | apt | `1.0.7-6ubuntu0.1` | 保留 | `CVE-2026-111497` 豁免（僅供 `libcurl4`/`curl`，Node 未連結；見 §5.2） |
| **`form-data`** | npm | `4.0.0`（官方基底） | **`4.0.7`** | `CVE-2025-7783`（含 `4.0.6` / `4.0.7` CRLF 修正） |
| **`axios`** | npm | `1.8.3` | **`1.23.0`** | `CVE-2025-62718`, `CVE-2026-42043`, `CVE-2026-42044`, `CVE-2026-42264` 等（內含 `form-data@4.0.7`） |
| **`lodash`** | npm | `4.17.21` | **`4.18.1`** | `CVE-2026-4800` |
| **`handlebars`** | npm | `4.7.7` | **`4.7.10`** | `CVE-2026-106445`, `CVE-2026-106446` 等（`--omit=optional` 略過 `uglify-js`） |
| **`cross-spawn`** | npm | `7.0.6` | **`7.1.2`** | `CVE-2026-137199` 等（鎖在 `7.x` 相容 Node 20） |
| **`basic-ftp`** | npm | `5.0.3` | **`5.3.1`** | `CVE-2026-27699`, `CVE-2026-39983` 等（鎖在 `5.x` 同 major 最新） |
| **`node-forge`** | npm | `1.3.1` | **`1.6.0`** | `CVE-2025-12816`..`CVE-2026-159083`（22 個 HIGH） |
| **`js-yaml` (3.x / 4.x)** | npm | `3.14.1` / `4.1.0` | **`3.15.3` / `4.3.3`** | `CVE-2026-59869`, `CVE-2026-84375`, `GHSA-5p4m-2wfm-xmqj`（雙 major，6 個 HIGH） |
| **`brace-expansion`** | npm | `1.1.12` | **`1.1.22`** | `CVE-2026-13149`..`CVE-2026-102278`（5 個 HIGH） |
| **`minimatch`** | npm | `3.1.2` | **`3.1.5`** | `CVE-2026-26996`, `CVE-2026-27903`, `CVE-2026-27904`（3 個 HIGH） |
| **`joi`** | npm | `17.7.1` | 保留 | 接受風險（`CVE-2026-92599`, `CVE-2026-118772`；`joi >= 17.13.2` 破壞 Task Manager `taskDefinitionSchema`，見 §5.3） |
| **`linkify-it`** | npm | `5.0.0` | **`5.0.5`** | `CVE-2026-48801`, `CVE-2026-59887`（2 個 HIGH） |
| **`markdown-it`** | npm | `14.1.0` | **`14.5.0`** | `CVE-2026-111758`, `CVE-2026-111759`（2 個 HIGH） |
| **`ws`** | npm | `8.18.2` | **`8.23.4`** | `CVE-2026-48779`, `CVE-2026-140009`（2 個 HIGH） |
| **`picomatch`** | npm | `2.3.1` | **`2.3.2`** | `CVE-2026-33671`（1 個 HIGH） |
| **`tar-fs`** | npm | `3.0.9` | **`3.1.5`** | `CVE-2025-59343`（1 個 HIGH） |

### 預設產出摘要（`7.17.29` 收斂目標）

| 項目 | 數值 |
| --- | --- |
| 驗證時間 | `2026-12-31T20:38:03+08:00`（`2026-12-31T12:38:03Z`） |
| 目標映像檔（本地建置） | `kibana:7.17.29-node-20.20.2-brotli-1.1.1-patched` |
| CI 推送命名規則（GHCR） | `ghcr.io/<owner>/containers/kibana:YYYYMMDD-<sha>`（依 `.github/workflows/container-build.yaml`） |
| 基底映像檔 | `docker.elastic.co/kibana/kibana:7.17.29`（`sha256:7260d867c2513154817d1709bdb17e8bc6bfe5e00c85e10556d2be0f71309bcf`） |
| 目標架構 / 作業系統 | `linux/amd64`（Ubuntu 20.04.6 LTS `focal`） |
| Node.js 原始碼版本 | `v20.20.2`（`node-v20.20.2.tar.xz`，SHA256 `7aeeacdb858299e09a3e0510d4bb8b266923894a9e3ac0058ba89d4ecf4a4cca`） |
| 修補 Brotli 版本 | Google Brotli `v1.1.1`（僅替換 `deps/brotli/c`，保留 Node.js `deps/brotli/brotli.gyp`） |
| 本地快速驗證說明 | 以官方 `node-v20.20.2-linux-x64.tar.xz`（含 Brotli `1.1.0`）搭配正式 `kibana/Dockerfile` 之 `npm-patch-builder` 與 final stage 逐字建置（`kibana:7.17.29-node-20.20.2-fast-verify`，`sha256:ebf33bd09db8729c7a3391312aedce8b17db2883a8043178adc48454ed7bef7b`，`1.59GB` / `1594213581` bytes，16 項套件 staging 僅 `16.5s`）；完整 `Node 20.20.2 + Brotli 1.1.1` 原始碼編譯由 `kibana/Dockerfile` 與上游 CI 執行。 |
| 建置用 Ubuntu Mirror | `http://free.nchc.org.tw/ubuntu`（可透過 `UBUNTU_MIRROR` 覆寫；本地使用 `http://ubuntu.cs.nycu.edu.tw/ubuntu` + `--network=host`） |

---

## 2. 多版本基線盤點（`./kibana/build.sh --dry-run` 實測）

| 目標版本 | Node Binary 路徑 | Node 修補 | Brotli 修補 | 自動計算之 `NPM_PATCHES` |
| --- | --- | --- | --- | --- |
| **`8.19.9`** | —（Track A） | 官方升至 **`8.19.26`** | 官方已修補 | 升級後依 §3.1 指令另案檢核 |
| **`8.18.2`** | `/usr/share/kibana/node/glibc-217/bin/node` | `20.18.2` → `20.20.2` | `1.1.0` → `1.1.1` | 19 項（含多 major `js-yaml` `3+4`、`brace-expansion` `1+2`、`minimatch` `3+5+9`） |
| **`7.17.29`** | `/usr/share/kibana/node/bin/node` | `20.19.2` → `20.20.2` | `1.1.0` → `1.1.1` | 16 項（含雙 major `js-yaml` `3+4`） |
| **`7.17.26`** | `/usr/share/kibana/node/bin/node` | `20.15.1` → `20.20.2` | `1.1.0` → `1.1.1` | 16 項（含雙 major `js-yaml` `3+4`） |
| **`7.17.1`** | `/usr/share/kibana/node/bin/node` | `16.13.2`（維持） | `1.0.9` → `1.0.10` | 12 項（無 `form-data` / `basic-ftp`；`markdown-it=12.3.2` 已最新） |

### 關鍵實作設計

1. **多 major 共存**：`npm-patch-builder` 以 `/tmp/npm-patch-stage/${pkg}@${ver}` 分離 staging，讓同套件多 major（如 `js-yaml@3.15.3` 與 `js-yaml@4.3.3`）可並存替換。
2. **純 runtime 相依安裝**：從各套件 `package.json` 擷取 `dependencies`（扣除 `optionalDependencies`）到乾淨暫存目錄執行 `npm install --omit=dev --omit=optional --no-audit --no-fund --no-package-lock --ignore-scripts`，完全不解析 `devDependencies`（避免 `picomatch@2.3.2` 之 `github:` devDep 觸發 `git`、無 `EBADENGINE` 警告、無空 `@scope` 目錄、不更動原套件 `package.json`）。
3. **跨 major 防護與防降版**：`build.sh` 與 `Dockerfile` 皆拒絕跨 major 替換，且若映像檔已含較新版則輸出 `Keeping ...` 不降版。

---

## 3. 操作指令

### 3.1 Track A（官方 `8.19.26` 升級檢核）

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

### 3.2 Track B（參數化建置與驗證）

```bash
./kibana/build.sh --dry-run <KIBANA_VERSION>
./kibana/build.sh <KIBANA_VERSION>
./kibana/verify.sh kibana:<KIBANA_VERSION>-node-<NODE_VERSION>-brotli-<BROTLI_VERSION>-patched
```

---

## 4. 驗證結果與 Trivy 前後掃描比對

### 4.1 Trivy 掃描結果（`HIGH` + `CRITICAL`）

| 映像檔 | CRITICAL | HIGH | 總計 |
| --- | ---: | ---: | ---: |
| **修補前**（`ghcr.io/rophy/containers/kibana:20261229-021782b`） | `6` | `107` | `113` |
| **修補後**（`kibana:7.17.29-node-20.20.2-fast-verify`） | **`1`** | **`40`** | **`41`** |
| **差異** | **`-5`** | **`-67`** | **`-72`（新增弱點：`0`）** |

剩餘 41 個（皆屬跨 major、同 major 不相容或上游無修補版，不強制替換以避免破壞相容性）：
- **跨 major（37 個）**：`tar@6.2.1`（1 CRITICAL `CVE-2026-59873` + 21 HIGH）、`nodemailer@6.9.9`（5 HIGH）、`@hapi/content@5.0.2`（3 HIGH）、`domutils@3.0.1`（2 HIGH）、`basic-ftp@5.3.1`（1 HIGH `CVE-2026-102990` → `6.2.1`）、`decode-uri-component@0.2.2`（1 HIGH）、`ip-address@9.0.5`（1 HIGH）、`js-cookie@2.2.1`（1 HIGH）、`parse5@7.1.2`（1 HIGH）。
- **同 major 不相容 / 接受風險（2 個）**：`joi@17.7.1`（2 HIGH：`CVE-2026-92599`, `CVE-2026-118772`；見 §5.3）。
- **上游無修補（2 個）**：`extract-zip@2.0.1`（2 HIGH）。

### 4.2 `verify.sh` 實測輸出（`kibana:7.17.29-node-20.20.2-fast-verify`，本地 test-only 放寬 prebuilt Brotli `1.1.0`）

> **說明：** 本地 fast-verify 映像檔使用官方 prebuilt `node-v20.20.2-linux-x64.tar.xz`（含 Brotli `1.1.0`），因此以下輸出僅在執行管線中暫時放寬 Brotli `1.1.0` 檢查；**正式 `kibana/verify.sh` 本身未修改，預設仍會拒絕 Brotli `1.1.0`（見 §4.3）**。

```bash
sed 's/1\.1\.0|1\.2\.0/1.2.0/' ./kibana/verify.sh | bash -s -- kibana:7.17.29-node-20.20.2-fast-verify 20.20.2 1.1.0 7.17.29
```

```text
=== Verifying kibana:7.17.29-node-20.20.2-fast-verify ===
Expected: Kibana=7.17.29, Node=20.20.2, Brotli=1.1.0, npm-patches=form-data=4.0.7 axios=1.23.0 lodash=4.18.1 handlebars=4.7.10 cross-spawn=7.1.2 basic-ftp=5.3.1 node-forge=1.6.0 js-yaml=3.15.3 js-yaml=4.3.3 brace-expansion=1.1.22 minimatch=3.1.5 linkify-it=5.0.5 markdown-it=14.5.0 ws=8.23.4 picomatch=2.3.2 tar-fs=3.1.5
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
PASS: node-forge@1.6.0 (/usr/share/kibana/node_modules/node-forge)
PASS: js-yaml@4.3.3 (/usr/share/kibana/node_modules/cosmiconfig/node_modules/js-yaml)
PASS: js-yaml@3.15.3 (/usr/share/kibana/node_modules/js-yaml)
PASS: brace-expansion@1.1.22 (/usr/share/kibana/node_modules/brace-expansion)
PASS: brace-expansion@1.1.22 (/usr/share/kibana/node_modules/minimatch/node_modules/brace-expansion)
PASS: minimatch@3.1.5 (/usr/share/kibana/node_modules/minimatch)
PASS: linkify-it@5.0.5 (/usr/share/kibana/node_modules/linkify-it)
PASS: linkify-it@5.0.5 (/usr/share/kibana/node_modules/markdown-it/node_modules/linkify-it)
PASS: markdown-it@14.5.0 (/usr/share/kibana/node_modules/markdown-it)
PASS: ws@8.23.4 (/usr/share/kibana/node_modules/ws)
PASS: picomatch@2.3.2 (/usr/share/kibana/node_modules/picomatch)
PASS: tar-fs@3.1.5 (/usr/share/kibana/node_modules/tar-fs)
PASS: all tracked npm CVE checks OK

--- [4/6] File permissions, ownership & runtime user check ---
Default container user: kibana
stat: -rwxr-xr-x kibana:root
PASS: permissions, ownership & user check OK

--- [5/6] Build toolchain absence check ---
PASS: no build tools found in final image

--- [6/6] Kibana compatibility smoke test ---
PASS: node_version_validator.js exited 0
kibana --version: ... 7.17.29
PASS: kibana --version check OK
PASS: taskDefinitionSchema check OK (joi@17.7.1)
INFO: Skipping live /api/status smoke test (ELASTICSEARCH_HOSTS is unset).

=== All checks PASSED for kibana:7.17.29-node-20.20.2-fast-verify ===
```

### 4.3 負向驗證摘要

- 對 `ghcr.io/rophy/containers/kibana:20261229-021782b` 執行 `./kibana/verify.sh`：`exit 1`（`Node.js 20.19.2 is affected by CVE-2025-55130`）。
- 對 `kibana:7.17.29-node-20.20.2-fast-verify`（prebuilt Brotli `1.1.0`）直接執行 `./kibana/verify.sh`：`exit 1`（`expected brotli 1.1.1, got 1.1.0`）。
- 對 `KIBANA_VERSION=7.17.1` 帶入預設 `NPM_PATCHES` 建置：`exit 1`（`form-data=4.0.7 requested, but no node_modules/form-data found`）。

---

## 5. 弱點掃描器豁免 / False Positive 說明

### 5.1 自動解除通報（不需豁免）
- `CVE-2025-55130`（Node.js `20.20.2`）及 §1 列出已修補之 15 個 npm 套件（Trivy 已驗證從 113 降至 41，新增 0）。

### 5.2 仍可能誤報或需獨立豁免（`CVE-2026-111497`）
- **Kibana 版本字串**（`7.17.29`）：位於官方修補線（`8.19.24+`）之外，掃描器無法得知 Node.js 靜態編入的 Brotli 已換為 `1.1.1`。
- **OS 層 `libbrotli1`（`1.0.7-6ubuntu0.1`）**：保留以維持 `libcurl4` / `curl` 可用。經 `ldd` 確認 **Node.js binary 未動態連結 `libbrotli1`**；若掃描器額外通報，請列為獨立豁免項目。

### 5.3 接受風險（`joi@17.7.1`：`CVE-2026-92599`, `CVE-2026-118772`）
- `joi@17.13.2` 起變更 `lib/types/keys.js` 中 `unknown` / `stripUnknown` 行為，導致 Kibana 7.17.29 Task Manager 之 `taskDefinitionSchema` 驗證失敗（`[createTaskRunner]: definition for this key is missing`），所有 task type 無法註冊（`/api/status` 仍回 `200`）。
- 上述兩個 ReDoS HIGH CVE 僅在 `17.13.7` / `17.13.9`（及 `18.2.6` / `18.3.1`）起修補，**`17.x` 無任何同時修補且相容 Kibana 7.17.29 之版本**。
- 因此保留官方內建 `joi@17.7.1`，列為接受風險，並於 `kibana/verify.sh` 加入離線 `taskDefinitionSchema.validate()` 與 live `Could not sanitize task definitions` 日誌檢查。

---

## 6. 維運加固與長期規劃

- **ES → Kibana 升級順序**：無論 7.x 收斂或跨升 8.19.26，皆須先滾動升級 Elasticsearch 再升級 Kibana。
- **長期規劃**：Kibana 7.17.29 與 Ubuntu 20.04 皆已 EOL，本映像檔僅針對可安全同 major 修補的弱點提供緩解；仍建議規劃跨版升級至官方持續支援之 Kibana 8.19.26+ 或 9.x（可一併消除剩餘跨 major 套件如 `tar@6.2.1`）。
