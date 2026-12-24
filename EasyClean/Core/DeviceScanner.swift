//
//  DeviceScanner.swift
//  EasyClean
//
//  iOS 模拟器、模拟器运行时、设备调试符号、Android 模拟器与 SDK 组件。
//  这些通常是开发者 Mac 上最占空间的东西（动辄上百 GB）。
//
//  注意：~/Library/Developer/CoreDevice/DeviceFS 是 Xcode 挂载的虚拟文件系统，
//  映射的是已启动模拟器的数据，本身不占磁盘空间，不能统计也不能删除。
//

import Foundation

nonisolated enum DeviceScanner {
    @concurrent
    static func findAll() async -> [CleanItem] {
        var items: [CleanItem] = []
        if Shell.hasDeveloperTools {
            items += simulators()
            items += simulatorRuntimes()
        }
        items += deviceSupport()
        items += android()
        return items
    }

    // MARK: iOS 模拟器

    private static let iso = ISO8601DateFormatter()

    private static func simulators() -> [CleanItem] {
        guard let root = Shell.json("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"]) as? [String: Any],
              let byRuntime = root["devices"] as? [String: [[String: Any]]] else { return [] }

        var items: [CleanItem] = []
        for (runtime, devices) in byRuntime {
            let runtimeName = prettyRuntime(runtime)
            for device in devices {
                guard let udid = device["udid"] as? String,
                      let name = device["name"] as? String,
                      let dataPath = device["dataPath"] as? String else { continue }
                let available = device["isAvailable"] as? Bool ?? true
                let booted = (device["state"] as? String) == "Booted"
                let size = (device["dataPathSize"] as? Int64 ?? 0) + (device["logPathSize"] as? Int64 ?? 0)
                let lastUsed = (device["lastUsedAt"] as? String).flatMap(iso.date(from:))

                var detail = available ? "\(runtimeName) 模拟器" : "\(runtimeName) 运行时已移除，模拟器已不可用"
                if booted { detail += " · 运行中" }
                items.append(CleanItem(
                    url: URL(fileURLWithPath: dataPath).deletingLastPathComponent(),
                    title: name,
                    tag: available ? runtimeName : "不可用",
                    detail: detail,
                    size: size > 0 ? size : nil,
                    lastModified: lastUsed,
                    action: .simulator(udid: udid),
                    inUse: booted
                ))
            }
        }
        return items
    }

    /// com.apple.CoreSimulator.SimRuntime.iOS-27-2 → iOS 27.2
    private static func prettyRuntime(_ identifier: String) -> String {
        let last = identifier.split(separator: ".").last.map(String.init) ?? identifier
        let parts = last.split(separator: "-")
        guard let platform = parts.first else { return last }
        let version = parts.dropFirst().prefix(2).joined(separator: ".")
        let name = platform == "xrOS" ? "visionOS" : String(platform)
        return version.isEmpty ? name : "\(name) \(version)"
    }

    // MARK: 模拟器运行时

    private static func simulatorRuntimes() -> [CleanItem] {
        guard let root = Shell.json("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"]) as? [String: [String: Any]] else {
            return []
        }
        let runtimes = root.values.filter { ($0["state"] as? String) != "Deleting" && ($0["deletable"] as? Bool ?? true) }

        // 每个平台保留一个最新的可用运行时：标记为谨慎，全选时不会被勾上。
        // 同一版本有多个构建（例如 beta 和正式版）时，保留最近使用的那个。
        func rank(_ runtime: [String: Any]) -> (String, String) {
            (runtime["version"] as? String ?? "", runtime["lastUsedAt"] as? String ?? "")
        }
        var keep: [String: (id: String, rank: (String, String))] = [:]
        for runtime in runtimes where (runtime["state"] as? String) == "Ready" {
            guard let id = runtime["identifier"] as? String else { continue }
            let platform = runtime["platformIdentifier"] as? String ?? ""
            let candidate = rank(runtime)
            if let current = keep[platform] {
                let order = candidate.0.compare(current.rank.0, options: .numeric)
                let newer = order == .orderedDescending || (order == .orderedSame && candidate.1 > current.rank.1)
                if !newer { continue }
            }
            keep[platform] = (id, candidate)
        }
        var versionCount: [String: Int] = [:]
        for runtime in runtimes {
            versionCount["\(runtime["platformIdentifier"] ?? "")-\(runtime["version"] ?? "")", default: 0] += 1
        }

        return runtimes.compactMap { runtime in
            guard let id = runtime["identifier"] as? String,
                  let path = runtime["path"] as? String else { return nil }
            let platform = runtime["platformIdentifier"] as? String ?? ""
            let version = runtime["version"] as? String ?? ""
            let build = runtime["build"] as? String ?? ""
            let state = runtime["state"] as? String ?? ""
            let platformName = switch platform.split(separator: ".").last ?? "" {
            case "iphonesimulator": "iOS"
            case "watchsimulator": "watchOS"
            case "appletvsimulator": "tvOS"
            case "xrsimulator": "visionOS"
            default: "模拟器"
            }
            let isNewest = keep[platform]?.id == id
            var detail = "运行时 \(build)"
            if state != "Ready" {
                detail += " · 状态异常（\(state)），建议删除"
            } else if isNewest {
                detail += " · 当前最新版本"
            } else if versionCount["\(platform)-\(version)", default: 0] > 1 {
                detail += " · 同版本的另一个构建，重复"
            }
            return CleanItem(
                url: URL(fileURLWithPath: path),
                title: "\(platformName) \(version) 运行时",
                tag: "模拟器运行时",
                detail: detail,
                size: runtime["sizeBytes"] as? Int64,
                lastModified: (runtime["lastUsedAt"] as? String).flatMap(iso.date(from:)),
                caution: isNewest,
                action: .simulatorRuntime(id: id)
            )
        }
    }

    // MARK: 设备调试符号

    private static func deviceSupport() -> [CleanItem] {
        let fm = FileManager.default
        let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode")
        var items: [CleanItem] = []
        for platform in ["iOS", "watchOS", "tvOS", "visionOS", "macOS"] {
            let folder = base.appendingPathComponent("\(platform) DeviceSupport")
            guard let children = try? fm.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                options: .skipsHiddenFiles
            ) else { continue }
            let dated = children.compactMap { url -> (URL, Date)? in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
                guard values?.isDirectory == true else { return nil }
                return (url, values?.contentModificationDate ?? .distantPast)
            }
            let latest = dated.max { $0.1 < $1.1 }?.0
            for (url, date) in dated {
                let isLatest = url == latest
                items.append(CleanItem(
                    url: url,
                    title: url.lastPathComponent,
                    tag: "\(platform) 调试符号",
                    detail: isLatest ? "最近连接的设备，保留可加快下次调试" : "真机调试符号，再次连接该系统版本的设备时会重新生成",
                    lastModified: date,
                    caution: isLatest
                ))
            }
        }
        return items
    }

    // MARK: Android

    private static func android() -> [CleanItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var items: [CleanItem] = []

        // 模拟器（AVD）
        let avdHome = ProcessInfo.processInfo.environment["ANDROID_AVD_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".android/avd")
        var usedImages: [String: [String]] = [:]  // system image 相对路径 → 使用它的模拟器
        let inis = (try? fm.contentsOfDirectory(at: avdHome, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "ini" } ?? []
        for ini in inis {
            let name = ini.deletingPathExtension().lastPathComponent
            let iniText = (try? String(contentsOf: ini, encoding: .utf8)) ?? ""
            let avdPath = value(for: "path", in: iniText) ?? avdHome.appendingPathComponent("\(name).avd").path
            let avdURL = URL(fileURLWithPath: avdPath, isDirectory: true)
            guard fm.fileExists(atPath: avdPath) else { continue }

            let config = (try? String(contentsOf: avdURL.appendingPathComponent("config.ini"), encoding: .utf8)) ?? ""
            if let image = value(for: "image.sysdir.1", in: config) {
                usedImages[normalizedImagePath(image), default: []].append(name)
            }
            let displayName = value(for: "avd.ini.displayname", in: config) ?? name.replacingOccurrences(of: "_", with: " ")
            let running = ((try? fm.contentsOfDirectory(atPath: avdPath)) ?? []).contains { $0.hasSuffix(".lock") }
            let modified = (try? avdURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            items.append(CleanItem(
                url: avdURL,
                title: displayName,
                tag: "Android 模拟器",
                detail: running ? "运行中" : "模拟器里安装的应用和数据会一起删除，可在 Android Studio 重新创建",
                lastModified: modified,
                action: .androidAVD(ini: ini),
                inUse: running
            ))
        }

        // SDK 组件
        let env = ProcessInfo.processInfo.environment
        let sdk = (env["ANDROID_HOME"] ?? env["ANDROID_SDK_ROOT"]).map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent("Library/Android/sdk")

        // system-images/<api>/<variant>/<abi>
        let images = sdk.appendingPathComponent("system-images")
        for api in subdirectories(images) {
            for variant in subdirectories(api) {
                for abi in subdirectories(variant) {
                    let relative = "system-images/\(api.lastPathComponent)/\(variant.lastPathComponent)/\(abi.lastPathComponent)"
                    let users = usedImages[relative] ?? []
                    items.append(CleanItem(
                        url: abi,
                        title: "\(api.lastPathComponent) · \(variant.lastPathComponent)",
                        tag: "Android 系统镜像",
                        detail: users.isEmpty ? "没有模拟器在使用，可在 SDK Manager 重新下载"
                                              : "被模拟器 \(users.joined(separator: "、")) 使用",
                        caution: !users.isEmpty
                    ))
                }
            }
        }

        // ndk/<version>
        let ndks = subdirectories(sdk.appendingPathComponent("ndk"))
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedAscending }
        for (index, ndk) in ndks.enumerated() {
            let isLatest = index == ndks.count - 1
            items.append(CleanItem(
                url: ndk,
                title: "NDK \(ndk.lastPathComponent)",
                tag: "Android NDK",
                detail: isLatest ? "最新版本" : "旧版本 NDK；若项目指定了此版本，构建时会重新下载",
                caution: isLatest
            ))
        }
        return items
    }

    private static func subdirectories(_ url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )) ?? []).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }

    private static func value(for key: String, in ini: String) -> String? {
        for line in ini.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == key {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func normalizedImagePath(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
