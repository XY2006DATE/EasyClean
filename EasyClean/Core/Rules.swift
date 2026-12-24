//
//  Rules.swift
//  EasyClean
//
//  定义哪些东西可以被清理：项目里的依赖/构建产物，以及全局的开发缓存。
//

import Foundation

/// 项目内可再生的目录规则：当某个目录名命中 `directory`，
/// 且其父目录中存在 `markers` 里任意一个文件时，认为它是可以安全删除的产物。
nonisolated struct ArtifactRule: Sendable, Hashable {
    let directory: String
    let ecosystem: String
    let markers: [String]
    /// 可选：目录内必须存在的文件（例如 venv 里的 pyvenv.cfg），用来进一步避免误判。
    var mustContain: String? = nil
    /// 额外检查：父目录中存在以这些后缀结尾的文件也算命中（如 .csproj）。
    var markerSuffixes: [String] = []
}

nonisolated enum Rules {
    static let artifacts: [ArtifactRule] = [
        // JavaScript / TypeScript
        ArtifactRule(directory: "node_modules", ecosystem: "Node.js", markers: ["package.json"]),
        ArtifactRule(directory: ".next", ecosystem: "Next.js", markers: ["package.json"]),
        ArtifactRule(directory: ".nuxt", ecosystem: "Nuxt", markers: ["package.json"]),
        ArtifactRule(directory: ".svelte-kit", ecosystem: "SvelteKit", markers: ["package.json"]),
        ArtifactRule(directory: ".turbo", ecosystem: "Turborepo", markers: ["package.json"]),
        ArtifactRule(directory: ".parcel-cache", ecosystem: "Parcel", markers: ["package.json"]),
        ArtifactRule(directory: ".angular", ecosystem: "Angular", markers: ["angular.json"]),
        // Rust
        ArtifactRule(directory: "target", ecosystem: "Rust", markers: ["Cargo.toml"]),
        // Swift / Apple
        ArtifactRule(directory: ".build", ecosystem: "Swift", markers: ["Package.swift"]),
        ArtifactRule(directory: "Pods", ecosystem: "CocoaPods", markers: ["Podfile"]),
        ArtifactRule(directory: "Carthage", ecosystem: "Carthage", markers: ["Cartfile"]),
        // JVM
        ArtifactRule(directory: "target", ecosystem: "Maven", markers: ["pom.xml"]),
        ArtifactRule(directory: "build", ecosystem: "Gradle", markers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]),
        ArtifactRule(directory: ".gradle", ecosystem: "Gradle", markers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]),
        // Flutter / Dart
        ArtifactRule(directory: ".dart_tool", ecosystem: "Flutter", markers: ["pubspec.yaml"]),
        ArtifactRule(directory: "build", ecosystem: "Flutter", markers: ["pubspec.yaml"]),
        // Python
        ArtifactRule(directory: ".venv", ecosystem: "Python", markers: [], mustContain: "pyvenv.cfg"),
        ArtifactRule(directory: "venv", ecosystem: "Python", markers: [], mustContain: "pyvenv.cfg"),
        ArtifactRule(directory: ".tox", ecosystem: "Python", markers: ["tox.ini", "pyproject.toml", "setup.py"]),
        ArtifactRule(directory: ".pytest_cache", ecosystem: "Python", markers: []),
        ArtifactRule(directory: ".mypy_cache", ecosystem: "Python", markers: []),
        ArtifactRule(directory: ".ruff_cache", ecosystem: "Python", markers: []),
        // Elixir
        ArtifactRule(directory: "_build", ecosystem: "Elixir", markers: ["mix.exs"]),
        ArtifactRule(directory: "deps", ecosystem: "Elixir", markers: ["mix.exs"]),
        // Haskell
        ArtifactRule(directory: ".stack-work", ecosystem: "Haskell", markers: ["stack.yaml"]),
        ArtifactRule(directory: "dist-newstyle", ecosystem: "Haskell", markers: [], markerSuffixes: [".cabal"]),
        // .NET
        ArtifactRule(directory: "bin", ecosystem: ".NET", markers: [], markerSuffixes: [".csproj", ".fsproj"]),
        ArtifactRule(directory: "obj", ecosystem: ".NET", markers: [], markerSuffixes: [".csproj", ".fsproj"]),
        // Zig
        ArtifactRule(directory: ".zig-cache", ecosystem: "Zig", markers: ["build.zig"]),
        ArtifactRule(directory: "zig-cache", ecosystem: "Zig", markers: ["build.zig"]),
        ArtifactRule(directory: "zig-out", ecosystem: "Zig", markers: ["build.zig"]),
        // C / C++
        ArtifactRule(directory: "cmake-build-debug", ecosystem: "CMake", markers: ["CMakeLists.txt"]),
        ArtifactRule(directory: "cmake-build-release", ecosystem: "CMake", markers: ["CMakeLists.txt"]),
    ]

    static let artifactNames: Set<String> = Set(artifacts.map(\.directory))

    /// 扫描时直接跳过、不再深入的目录。
    static let skipDirectories: Set<String> = [
        ".git", ".hg", ".svn", "Library", ".Trash", "Applications",
        ".cache", ".npm", ".cargo", ".rustup", ".gradle-global", ".m2", ".pnpm-store",
        "DerivedData", ".idea", ".vscode",
        // 大型仓库里随源码提交的第三方代码（如 Chromium 的 third_party 有数十万个目录），
        // 里面的 node_modules 等是仓库的一部分，不能删，跳过也让扫描快得多。
        "third_party", "vendor",
    ]

    /// 以用户主目录为扫描根时，第一层跳过这些非项目目录。
    static let skipInHome: Set<String> = [
        "Library", "Pictures", "Movies", "Music", "Public", "Applications", "go",
    ]

    /// 全局开发缓存（固定路径）。`~` 会被展开为用户主目录。
    static let devCaches: [CacheDefinition] = [
        CacheDefinition(name: "Xcode DerivedData", group: "Xcode", path: "~/Library/Developer/Xcode/DerivedData",
                        note: "编译中间产物，删除后首次编译会变慢"),
        CacheDefinition(name: "Xcode Archives", group: "Xcode", path: "~/Library/Developer/Xcode/Archives",
                        note: "历史打包归档，包含 dSYM，删除前请确认", caution: true),
        CacheDefinition(name: "模拟器缓存", group: "Xcode", path: "~/Library/Developer/CoreSimulator/Caches"),
        CacheDefinition(name: "Xcode 缓存", group: "Xcode", path: "~/Library/Caches/com.apple.dt.Xcode"),
        CacheDefinition(name: "SwiftPM 缓存", group: "Swift", path: "~/Library/Caches/org.swift.swiftpm"),
        CacheDefinition(name: "CocoaPods 缓存", group: "Swift", path: "~/Library/Caches/CocoaPods"),
        CacheDefinition(name: "Carthage 缓存", group: "Swift", path: "~/Library/Caches/org.carthage.CarthageKit"),

        CacheDefinition(name: "npm 缓存", group: "JavaScript", path: "~/.npm/_cacache"),
        CacheDefinition(name: "Yarn 缓存", group: "JavaScript", path: "~/Library/Caches/Yarn"),
        CacheDefinition(name: "pnpm Store", group: "JavaScript", path: "~/Library/pnpm/store",
                        note: "删除后 pnpm 项目需重新 install"),
        CacheDefinition(name: "Bun 缓存", group: "JavaScript", path: "~/.bun/install/cache"),
        CacheDefinition(name: "Deno 缓存", group: "JavaScript", path: "~/Library/Caches/deno"),
        CacheDefinition(name: "node-gyp", group: "JavaScript", path: "~/Library/Caches/node-gyp"),
        CacheDefinition(name: "Electron 缓存", group: "JavaScript", path: "~/Library/Caches/electron"),
        CacheDefinition(name: "Playwright 浏览器", group: "JavaScript", path: "~/Library/Caches/ms-playwright"),
        CacheDefinition(name: "Expo 模拟器 App 缓存", group: "JavaScript", path: "~/.expo/ios-simulator-app-cache"),
        CacheDefinition(name: "Expo APK 缓存", group: "JavaScript", path: "~/.expo/android-apk-cache"),
        CacheDefinition(name: "Expo Go", group: "JavaScript", path: "~/.expo/expo-go",
                        note: "下载的 Expo Go 客户端，需要时会重新下载"),
        CacheDefinition(name: "Chrome DevTools MCP", group: "JavaScript", path: "~/.cache/chrome-devtools-mcp"),

        CacheDefinition(name: "pip 缓存", group: "Python", path: "~/Library/Caches/pip"),
        CacheDefinition(name: "uv 缓存", group: "Python", path: "~/.cache/uv"),
        CacheDefinition(name: "Poetry 缓存", group: "Python", path: "~/Library/Caches/pypoetry"),
        CacheDefinition(name: "Hugging Face 缓存", group: "Python", path: "~/.cache/huggingface",
                        note: "已下载的模型，删除后需重新下载", caution: true),
        CacheDefinition(name: "ModelScope 缓存", group: "Python", path: "~/.cache/modelscope",
                        note: "已下载的模型，删除后需重新下载", caution: true),

        CacheDefinition(name: "Go 构建缓存", group: "Go", path: "~/Library/Caches/go-build"),
        CacheDefinition(name: "Go 模块缓存", group: "Go", path: "~/go/pkg/mod"),

        CacheDefinition(name: "Cargo Registry", group: "Rust", path: "~/.cargo/registry"),
        CacheDefinition(name: "Cargo Git", group: "Rust", path: "~/.cargo/git"),

        CacheDefinition(name: "Gradle 缓存", group: "JVM", path: "~/.gradle/caches"),
        CacheDefinition(name: "Gradle Wrapper", group: "JVM", path: "~/.gradle/wrapper/dists"),
        CacheDefinition(name: "Maven 仓库", group: "JVM", path: "~/.m2/repository",
                        note: "本地仓库，离线构建需要时请保留", caution: true),

        CacheDefinition(name: "Android 缓存", group: "Android", path: "~/.android/cache"),
        CacheDefinition(name: "Gradle 守护进程日志", group: "JVM", path: "~/.gradle/daemon"),

        CacheDefinition(name: "Flutter Pub 缓存", group: "Flutter", path: "~/.pub-cache"),
        CacheDefinition(name: "Dart 分析服务器缓存", group: "Flutter", path: "~/.dartServer"),
        CacheDefinition(name: "Homebrew 缓存", group: "工具", path: "~/Library/Caches/Homebrew"),
        CacheDefinition(name: "JetBrains 缓存", group: "工具", path: "~/Library/Caches/JetBrains"),
        CacheDefinition(name: "用户日志", group: "系统", path: "~/Library/Logs"),
    ] + editorCaches

    /// VS Code 系编辑器（Cursor、Antigravity 等）。只清理纯缓存，
    /// 不碰 User/globalStorage —— 那里保存着 AI 对话记录和插件数据。
    static let editorCaches: [CacheDefinition] = {
        let editors = ["Code", "Cursor", "Antigravity", "Windsurf", "Qoder", "Trae", "Kiro"]
        let parts: [(folder: String, label: String)] = [
            ("CachedData", "编译缓存"), ("CachedExtensionVSIXs", "扩展安装包"),
            ("Cache", "网页缓存"), ("Code Cache", "脚本缓存"), ("GPUCache", "GPU 缓存"), ("logs", "日志"),
        ]
        return editors.flatMap { editor in
            parts.map { part in
                CacheDefinition(name: "\(editor == "Code" ? "VS Code" : editor) \(part.label)", group: "编辑器",
                                path: "~/Library/Application Support/\(editor)/\(part.folder)")
            }
        }
    }()
}

nonisolated struct CacheDefinition: Sendable, Hashable {
    let name: String
    let group: String
    let path: String
    var note: String? = nil
    var caution: Bool = false

    var url: URL {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }
}
