# Volward

[![GitHub release](https://img.shields.io/github/v/release/ZakAnun/volward?label=release)](https://github.com/ZakAnun/volward/releases/latest)

跨平台桌面存储管家：更快找出占空间的文件，先预览、再浏览、最后安全删除。

**官网：** [volwardapp.com](https://www.volwardapp.com) · **下载：** [GitHub Releases（latest）](https://github.com/ZakAnun/volward/releases/latest)

> macOS 上验证最完整；Windows / Linux 已提供正式安装包与应用内更新。

---

## 用户使用

### 能做什么

| 能力 | 说明 |
|------|------|
| **渐进式扫描** | 启动或切换目录时先 `quick_list` 一层预览；后台异步扫描或从缓存恢复完整 catalog |
| **多列浏览** | Finder 式列视图；未扫完目录显示加载态，可 peek 优先补齐子树 |
| **按目录缓存** | 每个扫描根目录独立 manifest + index（`.pb`）；切回已完成目录优先 restore，不必重扫 |
| **增量扫描** | Settings 可开；基于目录指纹跳过未变化子树；暂停后可 resume |
| **分类与筛选** | 浏览态按 **Cache / Temp / Media / System** 筛选，支持「仅可删」与 Size/Name 排序 |
| **安全删除** | 删除前预览；确认后移入系统废纸篓，支持清空废纸篓 |
| **Home 仪表盘** | 容量概览、当前目标下最大子项、快捷切换 Home / Desktop / Downloads 等 |
| **AI Analyze** | 基于扫描结果的 AI 覆盖分析（Platform 积分或自带 API Key，需联网）；先在本机用规则筛出可安全判定的项目，再对其余内容分批请求 AI；支持开始前预检、后台分析、暂停与继续 |
| **应用内更新** | 检查 GitHub Releases，校验 SHA-256 后安装（可关自动下载） |

Rust 侧还实现了大文件、重复文件、相似照片、清理候选、应用占用、浏览器隐私等 **Capability 分析器**，目前主要通过 Session/FFI 与测试覆盖；**主界面用户入口以浏览 + AI Analyze 为主**。

### 典型流程

1. **首次启动**：恢复上次扫描根（或默认 Home）→ 即时预览 → 后台尝试 restore 缓存；若无有效缓存则 **自动开扫**。
2. 扫描进行中可进入 **Browse** 多列查看；`paths_seen` 等进度会持续更新。
3. 用筛选栏缩小范围，选中项目 → 删除预览 → 移入废纸篓。
4. 需要 AI 辅助时进入 **AI Analyze**（Settings 中配置 Platform / BYOK / 关闭）。Platform **全量分析**开始前会展示：已在本地判定的数量、仍需 AI 的部分、**预估积分**、账户余额与本次花费上限。
5. **切换扫描根**（Home 侧栏或设置）：`completed` 目录 restore；`empty` 自动扫；`paused` restore 后增量续扫。

### AI Analyze 与 Platform 积分

| 规则 | 说明 |
|------|------|
| **计费单位** | **1 积分 = 1 次** Platform 分析请求 |
| **分析方式** | 先用扫描分类、缓存/临时目录规则与系统知识在本机标记「可删 / 应保留」；仍不确定的再分批送 AI——先按**目录层级**归纳，再处理零散文件；目录上的结论可覆盖其下未单独分析的文件，以减少请求次数 |
| **无需联网的情况** | 若预检后所有项目都已在本地判定完毕，可直接得到结果，**不消耗积分** |
| **开始前** | 预检展示：本地已判定数量、仍需 AI 的数量、预估积分、账户积分、本次花费上限（在预估基础上留约 **20%** 缓冲，并与余额、Settings 上限取较小值）；Settings 中的单次上限若低于缓冲后的预估值，则无法开始 |
| **单次上限** | Settings「全量覆盖积分预算」默认 **100**；旧默认 **20** / **50** 会在读取时自动升到 100 |
| **积分包** | `trial` 100 / `standard` 220 / `plus` 550 / `max` 1200；**标价 USD** $1.49 / $2.99 / $6.49 / $12.99（Paddle 扣款）；`price_cny` 为按 7.2 汇率的隐含规划价 |
| **全量分析** | 可在后台进行；可 **暂停 / 继续**；已保存的结论不会重复扣费分析 |
| **失败与不完整** | 部分路径未返回结果时会标记为**需人工复核**；整批失败会暂停并列出相关路径；从失败状态继续前会提示确认（可能再次消耗积分） |
| **BYOK** | 按 token 预算计费；不走 Platform 积分 |

> **说明：** 整盘 Home 等大范围扫描时，预估积分仍可能较高；可在 Settings 提高单次上限、缩小扫描根后分次分析，或购买积分包。

### 安装

从 [Releases](https://github.com/ZakAnun/volward/releases/latest) 下载：

| 平台 | 文件 | 说明 |
|------|------|------|
| macOS (Apple Silicon) | `volward-*-macos-arm64.zip` | 解压拖入 `/Applications` |
| macOS (Intel) | `volward-*-macos-x64.zip` | 同上 |
| Windows | `VolwardSetup-*-windows-x64.exe` | Inno Setup 安装器 |
| Linux（推荐） | `Volward-*-linux-x86_64.AppImage` | `chmod +x` 后运行 |
| Linux（便携） | `volward-*-linux-x64.tar.gz` | 解压后运行 `bundle/volward` |

各安装包附带 `.sha256`；应用内更新会自动校验。

**首次运行提示**

- **macOS**（未签名）：右键 `volward.app` → **打开**；或 `xattr -cr /Applications/volward.app`
- **Windows**：SmartScreen →「更多信息」→「仍要运行」
- **Linux**：AppImage 需执行权限；`tar.gz` 解压即用

自动更新支持 macOS `.zip`、Windows 安装器、Linux AppImage；`tar.gz` 需手动下载。

### macOS 权限

- 未授予 **完全磁盘访问（FDA）** 时，仍可扫描普通可读目录。
- 深度访问 `~/Library`、Safari、Messages 等受 TCC 保护路径需要 FDA。
- 应用内会引导打开 **系统设置 → 隐私与安全性 → 完全磁盘访问**。

### 设置（Settings）

| 项 | 说明 |
|----|------|
| 主题 | 跟随系统 / 浅色 / 深色 |
| Accent | 6 种预设色 |
| 增量扫描 | 默认关闭；开启后 resume/自动扫会走 fingerprint 增量 |
| 语言 | 跟随系统 / 中文 / English |
| 自动下载更新 | 控制是否在后台预拉更新包 |
| AI | Off / Platform（`api.volwardapp.com`）/ BYOK |
| 全量覆盖积分预算 | Platform 模式下单次 scan 的积分花费上限（默认 100，与账户余额无关） |

偏好写入缓存目录下的 `settings.json`（键 `ai_full_run_budget_credits` 等；AI 密钥走 secure storage）。

### 本机数据位置

| 平台 | 缓存根目录 |
|------|------------|
| macOS | `~/Library/Application Support/Volward/` |
| Linux | `$XDG_DATA_HOME/volward/` 或 `~/.local/share/volward/` |
| Windows | `%APPDATA%\Volward\`（回退 `%LOCALAPPDATA%\Volward\`） |

主要子目录（均在上述根目录下）：

| 路径 | 内容 |
|------|------|
| `manifests/` | 每 root 的 manifest（目录指纹、`snapshot_path`） |
| `snapshots/` | 持久化 SnapshotIndex（`.pb`；旧版可能仍有 `.json`） |
| `root_records/` | 各 root 状态：`completed` / `paused` / `empty` / `scanning` |
| `pauses/` | 扫描中途 pause 的截断 baseline |
| `settings.json` | 主题、语言、增量扫描、自动更新、AI 模式与覆盖预算等 |
| `ai_coverage_job_<snapshot_id>.json` | 全量 AI 分析进度（已用/上限积分、暂停原因等） |
| `ai_coverage_verdicts_<snapshot_id>.jsonl` | 全量覆盖 verdict 追加记录 |

调试可设 `VOLWARD_CACHE_DIR` 指向临时目录（与 `SnapshotCache.cacheDir()` 一致）。

---

## 参与开发

### 技术栈

| 层 | 说明 |
|----|------|
| **UI** | Flutter 3（`apps/volward`，FVM 锁定 `stable`） |
| **核心** | Rust：`volward-core` 扫描/分类/index，`platform-desktop` 文件 walk |
| **FFI** | `volward-facade` → 各平台 `libvolward_facade` / `.dll` |
| **持久化** | `volward-index-pb`（SnapshotIndex protobuf） |
| **AI** | `volward-ai` + `server/`（`volward-platform-api` crate，可选部署） |
| **官网** | `apps/website`（Astro） |

Dart 通过 `VolwardNativeBridge` 兼容入口调用 Rust，具体 FFI 实现位于 `infrastructure/bridge/`。`VolwardSession` 装配 scan、catalog、deletion、capability 与 engine owners，保留公开 API 和剩余 AI/native 协调；职责与兼容入口见 [ARCHITECTURE](ARCHITECTURE.md)。

### 环境要求

| 工具 | 用途 |
|------|------|
| Rust stable | workspace 构建与测试 |
| FVM + Flutter stable | `apps/volward`（见 `.fvmrc`，通道名 `stable`） |
| `protoc` | `volward-facade` / index protobuf 生成 |
| macOS：Xcode + Apple ID | Debug 签名与 TCC 联调 |

**Flutter stable 说明：** 仓库与 CI 均使用 stable **通道**（非固定 patch 号）。`run_*_debug.sh` **不会**自动安装或升级 Flutter；日常 debug 前若尚未对齐，在 `apps/volward` 执行一次 `bash ../../scripts/ensure_fvm_stable.sh`（首次 `setup_macos.sh`、跑测试/format 时会自动调用）。Flutter 发布新 stable 后若 format 与 CI 不一致，可 `fvm remove stable && fvm install stable` 再 ensure。

### 仓库结构

[架构与模块边界](ARCHITECTURE.md) · [结构整理验收记录](docs/architecture/2026-11-13-acceptance.md)

```text
volward/
├── apps/volward/              # Flutter 桌面应用（见 apps/volward/README.md 模块表）
├── apps/website/              # 产品官网
├── crates/
│   ├── volward-core/          # foundation/index/classification/scan/persistence/deletion/capabilities/ai 分域（保留公开路径）
│   ├── volward-index-pb/      # index protobuf 编解码与原子写盘
│   ├── volward-facade/        # VolwardEngine + C API
│   ├── volward-ai/            # AI 协议与请求
│   ├── platform-desktop/      # jwalk 并行 walk、FDA 探测、quick_list
│   └── volward-cli/           # smoke / scan-bench
├── server/                    # volward-platform-api（Platform AI / 计费等）
├── proto/volward.proto
├── rules/desktop.yaml         # Tier-1 分类规则
├── rules/os_knowledge.yaml    # Tier-2 OS 知识库
└── scripts/                   # setup、test_core、发布
```

### 快速开始

**macOS（日常推荐）**

```bash
# 首次：Xcode → Settings → Accounts 登录 Apple ID
bash scripts/setup_macos.sh

cd apps/volward
bash ../../scripts/ensure_fvm_stable.sh   # debug 脚本内不含此步，见上文
bash scripts/run_macos_debug.sh
```

`run_macos_debug.sh` 仅：校验 Debug 签名 → `build_rust.sh` → `fvm flutter run -d macos`。  
可选 `--dart-define=VOLWARD_API_BASE=...`（默认 `https://api.volwardapp.com/v1`）。

**Linux**

```bash
cd apps/volward
bash ../../scripts/ensure_fvm_stable.sh   # 同上，debug 脚本内不含
bash scripts/run_linux_debug.sh   # 需 Linux 本机；会先 cargo build -p volward-facade
```

**Windows**

```bash
# 在 Windows 的 Git Bash / MSYS2 中（脚本会拒绝 WSL/macOS 的 uname）
cd apps/volward
bash ../../scripts/ensure_fvm_stable.sh   # 同上，debug 脚本内不含
bash scripts/run_windows_debug.sh
```

**Rust 变更后** 必须重新编译 native 库再跑 Flutter：

```bash
# macOS
cd apps/volward/macos && bash build_rust.sh
# Linux / Windows debug 脚本内已包含 cargo build -p volward-facade
```

**手动分步（macOS）**

```bash
cd apps/volward/macos && bash build_rust.sh
cd ..
fvm flutter pub get
fvm flutter run -d macos
```

### 扫描架构

```text
VolwardSession (Dart, main isolate 轮询进度 ~300ms)
  → startScanAsyncWithOptions(incremental)
      → VolwardEngine：1× std::thread 跑 run_index_scan
          → DesktopPlatform.walk_entries
              jwalk + Rayon 专用线程池（默认 min(CPU, 8)，至少 2）
          → SnapshotIndexBuilder
          → 完成：snapshots/{hash}.pb + manifests/{hash}.json
```

| 环节 | 并发 |
|------|------|
| 目录 walk | 默认 **2–8** 线程（`VOLWARD_SCAN_THREADS=1..32` 可覆盖） |
| 扫描任务 | **1** 个 Rust OS 线程（分类/index 在 walk 回调中串行处理） |
| Index restore | **1** 个 Rust worker（`start_load_index_from_path_async`） |
| Peek 子树 | Dart **Isolate**（`volwardPeekScanIsolate`） |
| 旧路径全量扫 | Dart Isolate + 独立 engine（无 Index API 时 fallback） |

当前 release 构建均带 Index API，**主扫描路径不再走 Isolate**。

### 验证与诊断

```bash
# curated 核心回归（与 CI 接近的子集）
bash scripts/test_core.sh          # rust + flutter
bash scripts/test_core.sh rust
bash scripts/test_core.sh flutter

# 更广覆盖
cargo test                         # 全 workspace
cd apps/volward && fvm flutter test

# CLI
cargo run -p volward-cli              # smoke（空 root 快速扫）
cargo run -p volward-cli -- scan-bench [--root PATH] [--entries N]
```

修改 `lib/l10n/app_*.arb` 后：

```bash
cd apps/volward && fvm flutter gen-l10n
# 提交 generated/ 下的 app_localizations*.dart
```

提交前建议：`bash scripts/install_git_hooks.sh`（pre-commit 含 dart format）。

### 常见环境变量

| 变量 | 作用 |
|------|------|
| `VOLWARD_CACHE_DIR` | 覆盖缓存根目录 |
| `VOLWARD_SCAN_THREADS` | walk 并行线程数（1–32） |
| `VOLWARD_API_BASE` | Debug 时 Platform API 地址 |
| `VOLWARD_RULES_PATH` | 覆盖 `rules/desktop.yaml` 路径 |

### 贡献建议

1. 改动后跑相关测试：`bash scripts/test_core.sh` 或 targeted `cargo test -p …` / `fvm flutter test test/…dart`。
2. Rust：`cargo fmt`；Dart：`bash scripts/check_dart_format.sh`。
3. UI 文案改 ARB 并 `gen-l10n`。
4. PR 请说明用户可见行为；较大改动可先开 Issue。

---

## 当前状态

**主路径（已可用）：** 预览 → 扫描或缓存 restore → 多列浏览 → 筛选 → 废纸篓删除 → 按 root 切换与恢复 → 应用内更新 → AI Analyze（Platform 积分预检与全量分析可暂停继续，或 BYOK，可选）。

**扫描分类（`classify.rs` / 筛选栏）：**

| 分类 | 扫描期行为 | 浏览筛选 |
|------|------------|----------|
| Cache / Temp | 低风险，文件默认可删 | 有独立 chip |
| Media | 媒体/安装包扩展名，默认不可删 | 有 |
| System | 受保护路径，不可删 | 有 |
| BuildArtifact | 如 `node_modules`、DerivedData，可删 | **无独立 chip**（仍计入 catalog） |
| AppData / Orphan / Duplicate | 枚举预留 | 无；重复等见 Capability 分析器 |

**已知限制：** macOS 正式签名/Notarization 未完成；超大规模 home（数十万 catalog 条目）restore 后首屏渲染仍偏重；Windows/Linux 联调深度低于 macOS。

---

## 许可证

Workspace crate 声明 **MIT**（见根目录 `Cargo.toml`）。
