# Volward

[![GitHub release](https://img.shields.io/github/v/release/ZakAnun/volward?label=release)](https://github.com/ZakAnun/volward/releases/latest)

跨平台桌面存储管家：更快找出占空间的文件，先预览、再浏览，确认后再安全删除。

**官网：** [volwardapp.com](https://www.volwardapp.com) · **下载：** [GitHub Releases（latest）](https://github.com/ZakAnun/volward/releases/latest)

macOS 上验证最完整。Windows 与 Linux 已提供正式安装包，也可在应用内检查更新。

## 能做什么

- **先看再扫。** 打开或切换目录时，先列出当前这一层，方便马上浏览；完整结果在后台扫描，或从上次保存的结果里恢复。
- **列式浏览。** 用类似 Finder 的多列视图逐层查看。还没扫完的目录会显示加载状态。
- **记住每个目录。** 每个扫描根目录单独保存结果。切回已经扫完的目录时，优先恢复上次结果，不必从头再扫。
- **增量扫描。** 在设置里打开后，未变化的子目录会沿用上次结果。扫描可以暂停，之后再继续。
- **筛选与排序。** 浏览时按缓存、临时文件、媒体、系统筛选，也可只看可清理项，并按大小或名称排序。
- **安全删除。** 删除前先确认数量和预计释放的空间；确认后移入系统废纸篓，需要时可以恢复。也可以清空废纸篓（此操作不可撤销）。
- **主页概览。** 查看磁盘已用、总量和可用空间，以及当前目标下最占空间的项目。可快速切到主目录、应用程序、桌面、下载、文稿，或自己选一个文件夹。
- **AI 磁盘分析（可选）。** 在本地规则之外，对仍不确定的内容给出「可安全移除 / 建议检查 / 保留」。需要联网，可在设置中关闭。
- **应用内更新。** 检查 GitHub Releases，校验文件后再安装。可以关掉后台自动下载。

## 怎么用

1. 首次打开会回到上次的扫描目录；没有记录时默认是主目录。应用先显示当前这一层，再尝试恢复上次结果。没有可用结果时会自动开始扫描。
2. 扫描过程中就可以进入浏览视图。主目录很大时，完整扫描可能要一会儿，界面上会持续更新已看到的项目数量。
3. 用筛选栏缩小范围，选中项目，在底部确认后移到废纸篓。
4. 需要进一步判断时，打开 **AI 磁盘分析**。应用会先用本机规则标出能确定的项目；如果已经全部判定完，可以直接看本地结论。其余内容再分批交给 AI，分析可以在后台进行，也可以暂停后继续。
5. 切换扫描范围时：已完成的目录直接恢复；还没扫过的目录会自动扫描；上次暂停的目录会先恢复，再接着增量扫描。

## 下载与安装

从 [Releases](https://github.com/ZakAnun/volward/releases/latest) 下载对应平台的安装包。每个包旁边都有 `.sha256`，应用内更新会自动校验。

| 平台 | 文件 | 安装 |
|------|------|------|
| macOS（Apple Silicon） | `volward-*-macos-arm64.zip` | 解压后拖入「应用程序」 |
| macOS（Intel） | `volward-*-macos-x64.zip` | 同上 |
| Windows | `VolwardSetup-*-windows-x64.exe` | 运行安装器 |
| Linux（推荐） | `Volward-*-linux-x86_64.AppImage` | `chmod +x` 后运行 |
| Linux（便携） | `volward-*-linux-x64.tar.gz` | 解压后运行 `bundle/volward` |

**第一次打开时**

- **macOS**（当前构建未签名）：在 `volward.app` 上右键，选择「打开」。也可以在终端执行 `xattr -cr /Applications/volward.app`。
- **Windows**：若出现 SmartScreen，选择「更多信息」，再选择「仍要运行」。
- **Linux**：AppImage 需要可执行权限；`tar.gz` 解压后即可运行。

应用内自动更新支持 macOS 的 `.zip`、Windows 安装器，以及 Linux AppImage。`tar.gz` 需要手动下载新版本。

## macOS 权限

不授予「完全磁盘访问」时，仍然可以扫描你有权限读取的普通目录。

要深入查看 `~/Library`、Safari、信息等受系统保护的位置，需要打开完全磁盘访问。应用里会引导你前往：

**系统设置 → 隐私与安全性 → 完全磁盘访问 → 启用 Volward**

## 设置

| 项目 | 说明 |
|------|------|
| 主题 | 跟随系统、浅色或深色 |
| 强调色 | 六种预设，用于按钮、选中态和进度 |
| 语言 | 跟随系统、中文或 English |
| 只显示可清理项 | 只列出判定为低风险的文件，目前主要是缓存和临时文件 |
| 增量扫描 | 默认关闭。打开后，再次扫描同一目录时会复用未变化的子目录 |
| 后台下载更新 | 发现新版本后是否先在后台下载，方便稍后安装 |
| AI 分析 | 关闭、Volward 平台，或自带 DeepSeek 密钥 |

这些偏好保存在本机，不会上传。自带密钥保存在系统的安全存储里。

## AI 磁盘分析

这是可选功能。设置里有三种模式：

| 模式 | 说明 |
|------|------|
| 关闭 | 不使用 AI |
| Volward 平台 | 使用 Volward 的分析服务。需要联网，并先用邮箱验证码绑定账号 |
| 自带密钥 | 填写你自己的 DeepSeek API Key。请求直接发往 DeepSeek |

分析前会先说明将发送哪些信息：只有路径、大小和文件数量，不上传文件内容。平台模式经 Volward 服务器转发到 DeepSeek；自带密钥模式直接发给 DeepSeek。

开始后的过程：

1. 本机规则先标出可以确定的项目（可删或应保留）。
2. 若全部都能在本地判定，可以直接查看结论，不必发起联网分析。
3. 仍不确定的内容按目录归纳后再处理零散文件。目录上的结论可以覆盖其下没有单独分析的文件。
4. 每条结果分为 **可安全移除**、**建议检查** 或 **保留**。你仍然要自己确认，然后才会移到废纸篓。
5. 全量分析可在后台运行，支持暂停和继续。已经保存的结论不会重复分析。
6. 有的路径没有返回结果时，会标成需要人工复核。某一批失败时分析会暂停，并列出相关路径；继续之前会再请你确认。

## 浏览时的分类

| 分类 | 含义 | 筛选 |
|------|------|------|
| 缓存 / 临时文件 | 低风险，默认可清理 | 筛选栏里有对应项 |
| 媒体 | 媒体或安装包，默认不建议删除 | 有 |
| 系统 | 受保护路径，不可删除 | 有 |
| 构建产物 | 例如 `node_modules`、DerivedData，可以删除 | 没有单独筛选项，仍会计入结果 |

## 数据保存在哪里

扫描结果和设置都在本机：

| 平台 | 位置 |
|------|------|
| macOS | `~/Library/Application Support/Volward/` |
| Linux | `$XDG_DATA_HOME/volward/`，未设置时为 `~/.local/share/volward/` |
| Windows | `%APPDATA%\Volward\`，否则为 `%LOCALAPPDATA%\Volward\` |

其中主要包括各目录的扫描结果、目录状态（已完成、已暂停、未扫描、扫描中）、设置，以及 AI 分析进度和已保存的结论。删掉对应目录的缓存后，下次会重新扫描。

## 当前限制

- macOS 正式签名和公证尚未完成，所以第一次打开需要按上面的方式确认。
- 主目录特别大时，恢复上次结果后的第一屏可能较慢。
- Windows 和 Linux 可用，但日常验证深度仍低于 macOS。

## 许可证

本仓库中的 crate 使用 **MIT** 许可证，见根目录 `Cargo.toml`。

## 参与开发

界面在 `apps/volward`（Flutter），扫描与分类在 Rust workspace，官网在 `apps/website`。模块边界见 [ARCHITECTURE.md](ARCHITECTURE.md)，应用内目录说明见 [apps/volward/README.md](apps/volward/README.md)。

macOS 上从源码运行：

```bash
bash scripts/setup_macos.sh
cd apps/volward
bash ../../scripts/ensure_fvm_stable.sh
bash scripts/run_macos_debug.sh
```

Linux、Windows 分别使用 `apps/volward/scripts/run_linux_debug.sh` 和 `run_windows_debug.sh`。提交前可运行 `bash scripts/test_core.sh`。
