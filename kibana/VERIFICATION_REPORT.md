# Kibana — CVE-2026-111497 (Brotli) 與 CVE-2025-7783 (`form-data`) 修補驗證報告與多版本處置矩陣

本文件記錄自訂 Kibana 映像檔針對以下兩項弱點之建置參數、多版本基線盤點、驗證輸出與弱點掃描器說明：

- **CVE-2026-111497**（Brotli 解碼器越界寫入，CWE-787）：自行重新編譯 Node.js 內建 Brotli 函式庫。
- **CVE-2025-7783**（`form-data` 以可預測之 `Math.random()` 產生 multipart boundary，CWE-330）：升級 `form-data` 至該 major 最新修補版（`4.x` → `4.0.7`，同時涵蓋 `4.0.6` 之 `GHSA-hmw2-7cc7-3qxx` CRLF injection 與 `4.0.7` 之 `CVE-2026-145492` 延伸 CRLF injection 與 nullish `append` 修正）。

---

## 1. 預設產出摘要（`7.17.29` 收斂目標）

| 項目 | 數值 |
| --- | --- |
| 建置時間 | `2026-12-28T14:12:23+08:00`（`2026-12-28T06:12:23Z`；Node.js 20.19.2 / Brotli 1.1.1 原建於 `2026-12-20T11:28:14Z`，本次本地快速驗證透過暫存 Dockerfile 複用該 pre-built binary 套用 `form-data@4.0.7`；正式 `kibana/Dockerfile` 仍維持完整原始碼建置） |
| 目標映像檔（本地建置） | `kibana:7.17.29-brotli-1.1.1-form-data-4.0.7` |
| CI 推送命名規則（GHCR） | `ghcr.io/<owner>/containers/kibana:YYYYMMDD-<sha>`（依 `.github/workflows/container-build.yaml`） |
| 目標映像檔 ID | `sha256:e2c5beaadb6cd2d789d4371d95f015bc793f5653a450ca94c4e451c415759c48` |
| 映像檔大小 | `1.56GB`（`1559737482` bytes；基底 `docker.elastic.co/kibana/kibana:7.17.29` 為 `1.42GB`） |
| 基底映像檔 | `docker.elastic.co/kibana/kibana:7.17.29` |
| 基底映像檔 Digest | `docker.elastic.co/kibana/kibana@sha256:7260d867c2513154817d1709bdb17e8bc6bfe5e00c85e10556d2be0f71309bcf` |
| 目標架構 / 作業系統 | `linux/amd64`（Ubuntu 20.04.6 LTS `focal`） |
| 建置環境（Builder Stage） | `ubuntu:20.04` + 原生 `gcc-10` / `g++-10`（`libstdc++6` `10.5.0-1ubuntu1~20.04` / `libc6` `2.31-0ubuntu9.18`，glibc `2.31`） |
| Node.js binary 路徑 | `/usr/share/kibana/node/bin/node` |
| Node.js 原始碼版本 | `v20.19.2`（`node-v20.19.2.tar.xz`，SHA256 `4a7ff611d5180f4e420204fa6f22f9f9deb2ac5e98619dd9a4de87edf5b03b6e`，建置時以 `SHASUMS256.txt` 驗證） |
| 修補 Brotli 版本 | Google Brotli `v1.1.1`（僅替換 `deps/brotli/c`，保留 Node.js `deps/brotli/brotli.gyp`） |
| 修補 `form-data` 版本 | npm `form-data@4.0.7`（`4.0.0` → `4.0.7`；19 個 runtime 相依套件隔離安裝於 `/usr/share/kibana/node_modules/form-data/node_modules/`，總大小約 `1.7M`） |
| 首次完整編譯耗時 | 約 46m43s（`builder 7/7` 約 2713.6s，自動依 RAM 上限使用 `-j4`）；本次本地快速驗證耗時約 `36s`（使用 `--network=host`） |
| 預設執行使用者 | `kibana`（`uid=1000(kibana) gid=1000(kibana) groups=1000(kibana),0(root)`） |
| 建置用 Ubuntu Mirror | `http://free.nchc.org.tw/ubuntu`（可透過 `UBUNTU_MIRROR` 覆寫；本地快速驗證使用備援 `http://ubuntu.cs.nycu.edu.tw/ubuntu`） |

---

## 2. 多版本基線盤點與雙軌處置矩陣

透過 `./kibana/build.sh --dry-run <KIBANA_VERSION>` 實際檢視各官方基底映像檔後之實測結果與建議處置路徑如下：

| 目標版本 | 處置軌道 | 建議處置路徑 | 基底 Digest | 偵測 OS / glibc | Node Binary 路徑 | 原 Node | 原 Brotli → 修補版 | 原 `form-data` → 修補版 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **`8.19.9`** | Track A（官方升級） | **先升 ES 再升 Kibana 至 `8.19.26`**（官方自 `8.19.24` 已修復 Brotli；升級後請一併確認 `form-data` 版本） | N/A（不需自編） | — | — | — | 官方已修補 | 升級後另案檢核 |
| **`8.18.2`** | Track A 優先 / Track B 備案 | 優先連同 ES 升至 `8.19.26`；若 ES 鎖死於 `8.18.2`，改用 `./kibana/build.sh 8.18.2` | `sha256:296b59122afc6aa3c537de96abd38c9d10bbb14eb66016eaaf6a541a76dd7580` | `ubuntu:20.04`（`2.31-0ubuntu9.17`） | `/usr/share/kibana/node/glibc-217/bin/node` | `20.18.2` | `1.1.0` → `1.1.1` | `4.0.0` → `4.0.7` |
| **`7.17.29`** | Track B（收斂基準） | **7.x 統一收斂至此版**（已建置驗證 `kibana:7.17.29-brotli-1.1.1-form-data-4.0.7`） | `sha256:7260d867c2513154817d1709bdb17e8bc6bfe5e00c85e10556d2be0f71309bcf` | `ubuntu:20.04`（`2.31-0ubuntu9.18`） | `/usr/share/kibana/node/bin/node` | `20.19.2` | `1.1.0` → `1.1.1` | `4.0.0` → `4.0.7` |
| **`7.17.26`** | Track B（備案） | 建議先將 ES/Kibana 收斂至 `7.17.29`；若 ES 鎖死於 `7.17.26`，改用 `./kibana/build.sh 7.17.26` | `sha256:ff1fe238c68c1c8a30dd924b5d1556af14d53caa9e35e8dc1d8544bdf34881ee` | `ubuntu:20.04`（`2.31-0ubuntu9.16`） | `/usr/share/kibana/node/bin/node` | `20.15.1` | `1.1.0` → `1.1.1` | `4.0.0` → `4.0.7` |
| **`7.17.1`** | Track B（備案） | 建議先將 ES/Kibana 收斂至 `7.17.29`；若 ES 鎖死於 `7.17.1`，改用 `./kibana/build.sh 7.17.1` | `sha256:e158b9f7d31f78ca3f36627ec9a0b38658093f6bbabd6c5416935361c7a8a710` | `ubuntu:20.04`（`2.31-0ubuntu9.2`） | `/usr/share/kibana/node/bin/node` | `16.13.2` | `1.0.9` → `1.0.10` | 未安裝（不適用） |

### 關鍵實測發現

1. **8.x Node Binary 路徑差異**：`8.18.2` 的執行檔位於 `/usr/share/kibana/node/glibc-217/bin/node`（而非 7.17 系列的 `/usr/share/kibana/node/bin/node`）。`build.sh` 與 `verify.sh` 已實作自動偵測並透過 `NODE_BIN_PATH` 傳遞給 `Dockerfile`。
2. **嚴禁跨版混用 binary**：`7.17.1`（Node `16.13.2` / Brotli `1.0.9`）、`7.17.26`（Node `20.15.1` / Brotli `1.1.0`）、`7.17.29`（Node `20.19.2` / Brotli `1.1.0`）與 `8.18.2`（Node `20.18.2` / Brotli `1.1.0`）各自對應不同 Node 次版本與 `node_version_validator.js` 嚴格檢查，必須針對該版本獨立編譯。
3. **Brotli 上游最小修補差異**：`google/brotli` 的 `v1.0.9...v1.0.10`、`v1.1.0...v1.1.1`、`v1.2.0...v1.2.1` 皆僅修改 4 個檔案（`README.md`/`CHANGELOG.md`、`c/common/version.h`、`c/dec/decode.c`、`c/include/brotli/decode.h`），無新增或移除 `.c` 檔，保留各 Node 版本原生的 `deps/brotli/brotli.gyp` 即可。
4. **編譯器 ABI 相容性**：`7.17.1`、`7.17.26`、`7.17.29`、`8.18.2` 的 runtime `libstdc++6` 最高符號皆為 `GLIBCXX_3.4.28`（glibc `2.31`）。Builder stage 使用 Ubuntu 官方 `gcc-10` / `g++-10`，確保 ABI 完全相容。
5. **`form-data` 相依套件隔離策略**：`form-data@4.0.7` 要求 `es-set-tostringtag@^2.1.0` 與 `hasown@^2.0.4`，但 Kibana `7.17.29` / `8.18.2` 頂層僅附帶 `es-set-tostringtag@2.0.3`、`hasown@2.0.2`（`7.17.26` 為 `es-set-tostringtag@2.0.1`）。因此 `form-data-builder` 階段使用剛編譯好的 Node.js 與內建 npm CLI，將 `form-data@4.0.7` 之 19 個 production 相依套件隔離安裝於 `form-data/node_modules/`，透過 Node.js 模組解析優先讀取，避免更動任何其他 Kibana 套件。`7.17.1` 未安裝 `form-data`，`build.sh` 會自動跳過修補。

---

## 3. Track A / Track B 操作指令

### 3.1 Track A（官方 `8.19.26` 升級檢核）

依 Elastic 升級順序**先滾動升級 Elasticsearch 至 `8.19.26`，再升級 Kibana 至 `8.19.26`**，完成後執行：

```bash
docker run --rm --entrypoint /bin/bash docker.elastic.co/kibana/kibana:8.19.26 -c '
  NODE_BIN=/usr/share/kibana/node/glibc-217/bin/node
  [ -x "$NODE_BIN" ] || NODE_BIN=/usr/share/kibana/node/bin/node
  "$NODE_BIN" -e "
    const fs = require(\"fs\");
    const pkgPath = \"/usr/share/kibana/node_modules/form-data/package.json\";
    const jsPath = \"/usr/share/kibana/node_modules/form-data/lib/form_data.js\";
    const formData = fs.existsSync(pkgPath)
      ? { version: require(pkgPath).version, hasMathRandom: fs.readFileSync(jsPath, \"utf8\").includes(\"Math.random\") }
      : \"not installed\";
    console.log({ node: process.versions.node, brotli: process.versions.brotli, formData });
  "
'
```

### 3.2 Track B（參數化自動偵測建置與驗證）

```bash
# 僅盤點並檢視將帶入 docker build 的參數（不實際編譯）
./kibana/build.sh --dry-run <KIBANA_VERSION>

# 實際建置（預設 tag 為 kibana:<KIBANA_VERSION>-brotli-<TARGET_BROTLI_VERSION>-form-data-<TARGET_FORM_DATA_VERSION>；
# 若基底未安裝或已修補 form-data，則省略 -form-data-<ver>）
./kibana/build.sh <KIBANA_VERSION>

# 驗證（自動讀取 image labels 預期版本，也可顯式傳入）
./kibana/verify.sh kibana:<KIBANA_VERSION>-brotli-<TARGET_BROTLI_VERSION>-form-data-<TARGET_FORM_DATA_VERSION>
```

---

## 4. `kibana:7.17.29-brotli-1.1.1-form-data-4.0.7` 修補前後驗證比對

### 4.1 `process.versions` 與 `form-data` 版本比對

| 欄位 | 修補前（`kibana:7.17.29`） | 修補後（`kibana:7.17.29-brotli-1.1.1-form-data-4.0.7`） | 狀態 |
| --- | --- | --- | --- |
| `node` | `20.19.2` | `20.19.2` | 一致 |
| `brotli` | **`1.1.0`**（受 CVE-2026-111497 影響） | **`1.1.1`**（已修補） | 已升級 |
| `form-data` | **`4.0.0`**（受 CVE-2025-7783 影響） | **`4.0.7`**（已修補，不含 `Math.random()`） | 已升級 |
| `arch` | `x64` | `x64` | 一致 |
| `modules` | `115` | `115` | 一致 |
| `v8` | `11.3.244.8-node.26` | `11.3.244.8-node.26` | 一致 |
| `openssl` | `3.0.15+quic` | `3.0.15+quic` | 一致 |
| `icu` | `76.1` | `76.1` | 一致 |
| `zlib` | `1.3.0.1-motley-82a5fec` | `1.3.0.1-motley-82a5fec` | 一致 |

### 4.2 `./kibana/verify.sh kibana:7.17.29-brotli-1.1.1-form-data-4.0.7` 完整驗證輸出

```text
=== Verifying kibana:7.17.29-brotli-1.1.1-form-data-4.0.7 ===
Expected: Kibana=7.17.29, Node=20.19.2, Brotli=1.1.1, form-data=4.0.7
Node binary: /usr/share/kibana/node/bin/node

--- [1/6] Node & Brotli version check ---
{
  node: '20.19.2',
  brotli: '1.1.1',
  arch: 'x64',
  modules: '115',
  v8: '11.3.244.8-node.26',
  openssl: '3.0.15+quic',
  icu: '76.1'
}
PASS: version check OK

--- [2/6] Dynamic linking & zlib Brotli functional check ---
	linux-vdso.so.1 (0x000072642d790000)
	libdl.so.2 => /lib/x86_64-linux-gnu/libdl.so.2 (0x0000726428299000)
	libstdc++.so.6 => /lib/x86_64-linux-gnu/libstdc++.so.6 (0x00007264280b7000)
	libm.so.6 => /lib/x86_64-linux-gnu/libm.so.6 (0x0000726427f68000)
	libgcc_s.so.1 => /lib/x86_64-linux-gnu/libgcc_s.so.1 (0x0000726427f4d000)
	libpthread.so.0 => /lib/x86_64-linux-gnu/libpthread.so.0 (0x0000726427f2a000)
	libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x0000726427d38000)
	/lib64/ld-linux-x86-64.so.2 (0x000072642d792000)
PASS: ldd check OK (no missing libraries)
zlib brotli OK

--- [3/6] form-data (CVE-2025-7783) remediation & functional check ---
Found /usr/share/kibana/node_modules/form-data (version=4.0.7)
PASS: axios compatibility check OK
PASS: form-data functional check OK (boundary=--------------------------e27063cebfe72b1ffafcb735)

--- [4/6] File permissions, ownership & runtime user check ---
Default container user: kibana
-rwxr-xr-x 1 kibana root 101579744 Dec 20 11:28 /usr/share/kibana/node/bin/node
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

=== All checks PASSED for kibana:7.17.29-brotli-1.1.1-form-data-4.0.7 ===
```

> **負向驗證**：對僅修補 Brotli 尚未修補 `form-data` 之 `kibana:7.17.29-brotli-1.1.1` 執行 `./kibana/verify.sh kibana:7.17.29-brotli-1.1.1`，如預期於 `[3/6]` 失敗退出（`exit 1`）：`FAIL: form-data 4.0.0 at /usr/share/kibana/node_modules/form-data is affected by CVE-2025-7783`。
> **備註**：本驗證環境未提供測試用 Elasticsearch，因此即時 `/api/status` 冒煙測試未執行。可於具備 ES 之環境執行 `ELASTICSEARCH_HOSTS=http://<es-host>:9200 ./kibana/verify.sh` 補測。

---

## 5. 弱點掃描器豁免 / False Positive 說明

### 5.1 掃描器偵測結果差異（CVE-2026-111497 vs CVE-2025-7783）

- **CVE-2025-7783（`form-data`）**：此次修補直接更新 `/usr/share/kibana/node_modules/form-data/package.json` 為 **`4.0.7`**，Trivy、Grype、Nessus 等弱點掃描器會直接讀取該 `package.json` 版本號並**自動解除通報，不需申請豁免**。
- **CVE-2026-111497（Brotli）**：弱點掃描器仍可能依據下列中繼資料誤報為 False Positive：
  - **Kibana 版本字串**（`7.17.29`）：位於官方修補線（`8.19.24+` / `9.4.9+` / `9.5.6+`）之外，因為 7.17 已 EOL。
  - **Node.js 版本字串**（`20.19.2`）：此自訂 binary 保留了與 Kibana 相容的 `20.19.2` 版本字串，掃描器無法單從版本字串辨識內部靜態連結的 Brotli 原始碼已替換為 `1.1.1`。

因此，掃描器若持續針對 Node.js 內建 Brotli 通報 CVE-2026-111497，屬於已知的 **False Positive**，可檢附本報告與下列稽核指令輸出申請風險豁免。

### 5.2 關於 OS 層 `libbrotli1` 套件的額外說明

基底映像檔 `7.17.1`、`7.17.26`、`7.17.29`、`8.18.2` 皆另安裝有系統套件：

```text
ii  libbrotli1:amd64  1.0.7-6ubuntu0.1  library implementing brotli encoder and decoder (shared libraries)
```

經上述 `ldd /usr/share/kibana/node/bin/node` 驗證輸出確認，Kibana 執行期使用的 Node.js binary **完全未動態連結系統 `libbrotli1`**（僅連結 `libdl.so.2`、`libstdc++.so.6`、`libm.so.6`、`libgcc_s.so.1`、`libpthread.so.0`、`libc.so.6`）。若掃描器額外通報 OS 層 `libbrotli1` 弱點，請於豁免單中區分為獨立項目評估。

### 5.3 稽核人員獨立驗證指令

```bash
# 驗證 Node.js 內建 Brotli 版本（CVE-2026-111497）
docker run --rm --entrypoint /usr/share/kibana/node/bin/node \
  kibana:7.17.29-brotli-1.1.1-form-data-4.0.7 \
  -p "({ node: process.versions.node, brotli: process.versions.brotli })"

# 驗證 form-data 套件版本與 boundary 生成邏輯（CVE-2025-7783）
docker run --rm --entrypoint /usr/share/kibana/node/bin/node \
  kibana:7.17.29-brotli-1.1.1-form-data-4.0.7 \
  -e "const fs = require('fs'); const p = require('/usr/share/kibana/node_modules/form-data/package.json'); console.log({ version: p.version, hasMathRandom: fs.readFileSync('/usr/share/kibana/node_modules/form-data/lib/form_data.js','utf8').includes('Math.random') });"
```

預期輸出：

```text
{ node: '20.19.2', brotli: '1.1.1' }
{ version: '4.0.7', hasMathRandom: false }
```

---

## 6. 維運加固與後續追蹤建議

- **ES → Kibana 升級順序**：無論 7.x 收斂至 `7.17.29` 或 8.x 升級至 `8.19.26`，皆須先滾動升級 Elasticsearch 再升級 Kibana。
- **Kibana 設定加固**：即便已完成修補，仍建議於 `kibana.yml` 設定 `xpack.actions.allowedHosts` 限制 Outbound Connector 連線目標，並維持 `xpack.actions.ssl.verificationMode: full`。
- **周邊元件盤點**：若叢集前端或 Service Mesh 使用 Istio / Envoy，請另案確認其內建 Brotli 函式庫是否已升級至修補版本。
- **長期規劃**：Kibana 7.17.29 已於 2026-01-15 EOL，本映像檔僅針對 CVE-2026-111497 之 Brotli 解碼器與 CVE-2025-7783 之 `form-data`（含後續 `4.0.6` / `4.0.7` CRLF 修正）提供緩解；仍建議規劃跨版升級至官方持續支援之 Kibana 8.19.26+ 或 9.x。
