# Volward Flutter App

跨平台桌面 Flutter UI，依赖同仓库 Rust `libvolward_facade` 原生库；以下运行示例针对 macOS。支持即时目录预览、后台 checkpoint 合并与点击优先 Peek。

完整说明、功能列表与仓库结构见 **[仓库根目录 README](../../README.md)**。

## 运行

```bash
# 首次：在仓库根目录安装依赖 + 本地签名配置
#   cd ../.. && bash scripts/setup_macos.sh
# 若已在本目录（apps/volward），等价于：
bash ../../scripts/setup_macos.sh

# 日常：先对齐 stable，再预检 Debug 签名、重建 Rust 并启动 macOS
bash ../../scripts/ensure_fvm_stable.sh
bash scripts/run_macos_debug.sh

# 如需手动分步
cd macos && bash build_rust.sh
cd ..
fvm flutter pub get
fvm flutter run -d macos
```

## 测试

```bash
bash ../../scripts/test_core.sh flutter
```

## 主要模块

完整 owner、依赖方向、兼容入口与验证范围见 [ARCHITECTURE](../../ARCHITECTURE.md)。以下路径相对本目录。

| 路径 | 职责 |
|------|------|
| `lib/directory_details_page.dart` | 主页面装配；`lib/home_page.dart` 保留兼容入口 |
| `lib/features/browse/controllers/` | Browse 选择、列导航、查询、actions 与扫描展示；基类仍承担启动/订阅协调 |
| `lib/core/catalog/` | CatalogReader、DirectoryBrowseSession 与注入 reader 的 SnapshotCatalog；feature 同名入口为转发 |
| `lib/core/session/catalog_session.dart` | catalog 版本、overlay、当前目录和刷新队列 |
| `lib/core/session/scan_session.dart` | 扫描、restore、root 切换、peek/checkpoint 与进度 owner |
| `lib/core/session/deletion_session.dart` | 删除操作和报告；配合 catalog owner 更新视图 |
| `lib/core/session/engine_host.dart` | engine、family ports 与 native lifetime owner |
| `lib/core/session/capability_session.dart` | Capability 分析、缓存与 job 轮询 |
| `lib/core/session/snapshot_persistence.dart` | session 状态读写与写入串行化 |
| `lib/core/contracts/` | scan/delete/native engine 端口和 host 契约 |
| `lib/volward_session.dart` | 兼容 facade、owner 装配、通知转发及剩余 AI/native 协调 |
| `lib/features/ai_coverage/ai_analysis_workspace.dart` | AI 工作区 canonical 入口；旧 widgets 入口保留兼容转发 |
| `lib/features/ai_coverage/controllers/` | AI workspace、coverage 与结果流程控制器 |
| `lib/features/ai_coverage/ports/workspace_ports.dart` | workspace 所需服务端口 |
| `lib/infrastructure/ai/ai_workspace_ports.dart` | 旧 AI 服务到 workspace 端口的适配 |
| `lib/features/ai_coverage/application/ai_coverage_coordinator.dart` | coverage 启动/恢复与 service 协调；通过注入的 application dependencies 执行环境副作用 |
| `lib/features/ai_coverage/application/ai_coverage_job_controller.dart` | batch 循环、cursor、预算与 wave 守卫 |
| `lib/infrastructure/ai/ai_settings_store.dart` | AI 配置与 provider 装配；积分预算默认 100，旧默认 20/50 读取迁移 |
| `lib/bridge/native_bridge.dart` | 兼容 FFI facade；实现位于 `lib/infrastructure/bridge/` |
| `lib/bridge/scan_worker.dart` | peek 与兼容扫描 Isolate；当前 Index 主扫描在 Rust worker 执行 |
| `lib/snapshot_catalog.dart` | 旧 catalog 适配入口，使用注册的 legacy reader |
| `lib/snapshot_cache.dart`、`lib/scan_root_record.dart` | snapshot/manifest 与 root 状态持久化 |
| `lib/settings_page.dart`、`lib/theme/`、`lib/l10n/` | 设置界面、主题与中英本地化 |
