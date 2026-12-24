<p align="center">
  <img src="docs/icon.png" width="128" alt="EasyClean icon">
</p>

<h1 align="center">EasyClean</h1>

<p align="center">简单、快速的 macOS 开发者空间清理工具<br>
A simple, fast disk cleaner for developers on macOS.</p>

---

## 功能

EasyClean 打开即自动扫描，把可以安全重新生成的内容按大小列出来，勾选后一键清理。

**空间分析** — 把整块磁盘算清楚：从 APFS 容器开始（系统卷、预启动、恢复、虚拟内存、数据卷），一直拆到具体文件夹，所有部分加起来正好等于系统报告的已用空间。受系统保护读不到的部分单独列为“无法统计”，不会凭空消失。每一项都标出其中 EasyClean 能清理多少，点一下直接跳到对应的清理页面。

**项目依赖** — 在你指定的目录里查找依赖与构建产物，只有旁边存在对应的项目文件时才会认定（例如 `target` 旁必须有 `Cargo.toml` 或 `pom.xml`），避免误删同名目录。

| 生态 | 清理的目录 |
| --- | --- |
| Node.js / 前端 | `node_modules` `.next` `.nuxt` `.svelte-kit` `.turbo` `.parcel-cache` `.angular` |
| Rust | `target` |
| Swift / Apple | `.build` `Pods` `Carthage` |
| JVM | `target`（Maven）`build` `.gradle`（Gradle） |
| Flutter | `.dart_tool` `build` |
| Python | `.venv` `venv` `.tox` `.pytest_cache` `.mypy_cache` `.ruff_cache` |
| 其他 | Elixir、Haskell、.NET、Zig、CMake |

默认扫描整个主目录（跳过“资源库”“图片”“音乐”等）。为了不误删，以下情况会被排除：

- 目录在 git 仓库里但没有被 `.gitignore` 忽略，说明它是提交进仓库的源码（例如 Chromium 自带的 `node_modules`）
- `third_party`、`vendor` 下随源码提交的第三方代码
- docker compose 的数据卷（如 `docker/volumes`）

可以按“多久没改动”筛选（1 个月 / 3 个月 / 半年），优先清理闲置项目。

**开发缓存** — Xcode DerivedData / DeviceSupport / 模拟器缓存、SwiftPM、CocoaPods、npm、Yarn、pnpm、Bun、pip、uv、Poetry、Go、Cargo、Gradle、Maven、Pub、Homebrew、JetBrains 等 30 多处。可能需要保留的（Xcode Archives、Maven 仓库、Hugging Face 模型）会标记为“谨慎”，全选时不会被勾上。

**模拟器与 SDK** — 开发者 Mac 上最占空间的部分：逐个列出 iOS 模拟器（含上次使用时间）、模拟器运行时（标出重复和异常的版本）、真机调试符号（按系统版本）、Android 模拟器、系统镜像和 NDK。模拟器和运行时通过 `xcrun simctl` 删除，不会弄乱 Xcode 的状态；运行中的模拟器不能勾选，每个平台最新的运行时、最近连接设备的调试符号、正在被模拟器使用的系统镜像默认不会被全选。

**应用缓存** — `~/Library/Caches` 下各个应用的缓存，按应用名显示；系统自身的缓存不会列出。

## 为什么快

- 用 `fts(3)` 直接遍历文件系统计算占用，比 `FileManager` 枚举快得多
- 先列出条目，再按 CPU 核数并行计算大小，结果逐个出现
- 硬链接只计一次（pnpm 等大量使用硬链接），显示的就是真实可释放的空间

## 安全

- 默认**移到废纸篓**，可以恢复；关闭该选项后直接永久删除，空间立即释放
- 清理前会弹出确认，显示条目数和总大小
- 只读目录（如 Go 模块缓存）会先恢复写权限再删除
- 不碰 `~/Library/Developer/CoreDevice/DeviceFS`：它是 Xcode 挂载的虚拟文件系统，看上去有几十 GB，实际不占空间
- 不碰编辑器的 `User/globalStorage`（Cursor 等的 AI 对话记录保存在这里）

## 下载

在 [Releases](https://github.com/XY2006DATE/EasyClean/releases/latest) 下载 `EasyClean-x.y.zip`，解压后把 EasyClean 拖进“应用程序”即可。安装包已用 Developer ID 签名并经过 Apple 公证，支持 macOS 14 及以上（Apple 芯片与 Intel）。

为了统计整块磁盘，建议在“系统设置 › 隐私与安全性 › 完全磁盘访问权限”中允许 EasyClean。

## 构建

需要 Xcode 27；编译出的应用支持 macOS 14 及以上。

```bash
git clone https://github.com/XY2006DATE/EasyClean.git
cd EasyClean
open EasyClean.xcodeproj
```

或者命令行构建：

```bash
xcodebuild -scheme EasyClean -configuration Release build
```

> EasyClean 关闭了 App Sandbox，因为它需要访问 `~/Library` 和 `~/.npm` 等隐藏目录，所以无法上架 Mac App Store。首次扫描“桌面”“文稿”时系统会请求授权。

## 添加新的清理规则

所有规则都在 [`EasyClean/Core/Rules.swift`](EasyClean/Core/Rules.swift)：

```swift
// 项目内产物：目录名 + 生态 + 判定用的项目文件
ArtifactRule(directory: "node_modules", ecosystem: "Node.js", markers: ["package.json"]),

// 全局缓存：固定路径
CacheDefinition(name: "npm 缓存", group: "JavaScript", path: "~/.npm/_cacache"),
```

欢迎提交 PR 补充更多工具。

## 项目结构

```
EasyClean/
├── EasyCleanApp.swift      应用入口
├── ContentView.swift       界面
├── OverviewView.swift      空间分析页面
└── Core/
    ├── Rules.swift         清理规则
    ├── Scanner.swift       扫描项目、缓存
    ├── DeviceScanner.swift 模拟器、运行时、Android SDK
    ├── DiskMap.swift       全盘空间分析
    ├── DiskLabels.swift    把路径翻译成易懂的名称
    ├── Shell.swift         调用 xcrun / git
    ├── DiskUsage.swift     基于 fts 的大小计算
    ├── Cleaner.swift       删除 / 移到废纸篓
    ├── AppModel.swift      状态
    └── Models.swift
scripts/make_icon.swift     生成应用图标
```

## 许可证

[MIT](LICENSE)
