import Foundation

public enum DeviceManagerError: LocalizedError, Sendable {
    case commandFailed(String)
    case deviceNotFound(String)
    case ambiguousDevices([PairedDevice])

    public var errorDescription: String? {
        switch self {
        case let .commandFailed(detail):
            return detail
        case let .deviceNotFound(selector):
            return "未在已配对设备中找到目标设备：\(selector)"
        case let .ambiguousDevices(devices):
            let list = devices.map { "\($0.name) (\($0.udid))" }.joined(separator: ", ")
            return "发现多台已配对 iOS 设备，请在设置中指定目标设备：\(list)"
        }
    }
}

public enum DeviceManager {
    public static func listPairedDevices(developerDir: String) async throws -> [PairedDevice] {
        let env = ProcessRunner.buildEnvironment(developerDir: developerDir)
        let output = await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: ["devicectl", "list", "devices", "--timeout", "15", "--json-output", "-"],
            environment: env,
            timeout: 25
        )
        guard output.exitCode == 0,
              let data = output.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let rawDevices = result["devices"] as? [[String: Any]]
        else {
            throw DeviceManagerError.commandFailed("读取已配对设备失败：\(output.stderr.isEmpty ? "exit \(output.exitCode)" : output.stderr)")
        }

        return parseDeviceList(rawDevices)
    }

    public static func parseDeviceList(_ rawDevices: [[String: Any]]) -> [PairedDevice] {
        var devices: [PairedDevice] = []
        for item in rawDevices {
            let props = item["properties"] as? [String: Any] ?? [:]
            let hw = props["hardware"] as? [String: Any] ?? item["hardwareProperties"] as? [String: Any] ?? [:]
            let conn = props["connection"] as? [String: Any] ?? item["connectionProperties"] as? [String: Any] ?? [:]
            let state = props["state"] as? [String: Any] ?? item["deviceProperties"] as? [String: Any] ?? [:]
            let legacyDev = item["deviceProperties"] as? [String: Any] ?? [:]

            guard let udid = hw["udid"] as? String, !udid.isEmpty else { continue }
            let coreID = item["identifier"] as? String ?? ""
            let name = (state["name"] as? String) ?? (legacyDev["name"] as? String) ?? udid
            let model = (hw["marketingName"] as? String) ?? (hw["productType"] as? String) ?? "iOS Device"
            let platform = hw["platform"] as? String ?? ""
            let reality = hw["reality"] as? String ?? ""
            let pairingState = conn["pairingState"] as? String ?? ""
            let tunnelState = (conn["state"] as? String) ?? (conn["tunnelState"] as? String) ?? "unknown"

            devices.append(
                PairedDevice(
                    udid: udid,
                    coreDeviceIdentifier: coreID,
                    name: name,
                    model: model,
                    platform: platform,
                    reality: reality,
                    pairingState: pairingState,
                    tunnelState: tunnelState
                )
            )
        }
        return devices
    }

    public static func resolveTargetDevice(
        preferredUDID: String?,
        fallbackDefaultUDID: String?,
        devices: [PairedDevice]
    ) throws -> PairedDevice {
        let selector = (preferredUDID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? preferredUDID : fallbackDefaultUDID)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let selector, !selector.isEmpty {
            let needle = selector.lowercased()
            if let matched = devices.first(where: {
                $0.udid.lowercased() == needle
                    || $0.coreDeviceIdentifier.lowercased() == needle
                    || $0.name.lowercased() == needle
            }) {
                return matched
            }
            throw DeviceManagerError.deviceNotFound(selector)
        }

        let iosPhysical = devices.filter(\.isPhysicalPairedIOS)
        if iosPhysical.count == 1, let only = iosPhysical.first {
            return only
        }
        if iosPhysical.isEmpty {
            throw DeviceManagerError.deviceNotFound("未找到已配对的物理 iOS 设备")
        }
        throw DeviceManagerError.ambiguousDevices(iosPhysical)
    }

    public static func probeReachabilityArguments(
        deviceUDID: String,
        bundleID: String? = nil,
        timeout: Int = 18
    ) -> [String] {
        var args = [
            "devicectl", "device", "info", "apps",
            "--device", deviceUDID,
            "--timeout", "\(timeout)",
            "--json-output", "-",
        ]
        if let bundleID, !bundleID.isEmpty {
            args.append(contentsOf: ["--bundle-id", bundleID])
        }
        return args
    }

    public static func probeReachability(
        device: PairedDevice,
        bundleID: String? = nil,
        developerDir: String,
        timeout: Int = 18
    ) async -> DeviceReachability {
        let env = ProcessRunner.buildEnvironment(developerDir: developerDir)
        let args = probeReachabilityArguments(deviceUDID: device.udid, bundleID: bundleID, timeout: timeout)
        let output = await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: args,
            environment: env,
            timeout: TimeInterval(timeout + 10)
        )
        if output.exitCode == 0,
           let data = output.stdout.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let info = root["info"] as? [String: Any],
           (info["outcome"] as? String) == "success"
        {
            let result = root["result"] as? [String: Any] ?? [:]
            let apps = result["apps"] as? [[String: Any]] ?? []
            let installed = Set(apps.compactMap { $0["bundleIdentifier"] as? String })
            let devApps: [InstalledDeveloperApp] = apps.compactMap { item in
                guard (item["builtByDeveloper"] as? Bool) == true,
                      let bid = item["bundleIdentifier"] as? String
                else { return nil }
                return InstalledDeveloperApp(
                    name: (item["name"] as? String) ?? bid,
                    bundleIdentifier: bid,
                    version: (item["version"] as? String) ?? "",
                    bundleVersion: (item["bundleVersion"] as? String) ?? ""
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return DeviceReachability(
                device: device,
                reachable: true,
                installedBundleIDs: installed,
                installedDeveloperApps: devApps,
                detail: "在线"
            )
        }

        let detail: String
        if output.timedOut {
            detail = "连接超时（不在同一 Wi-Fi 或设备未响应）"
        } else if !output.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            detail = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            detail = "暂不可达（exit \(output.exitCode)）"
        }
        return DeviceReachability(device: device, reachable: false, installedBundleIDs: [], installedDeveloperApps: [], detail: detail)
    }

    public static func launchApp(
        device: PairedDevice,
        bundleID: String,
        developerDir: String,
        timeout: Int = 25
    ) async throws {
        let env = ProcessRunner.buildEnvironment(developerDir: developerDir)
        let output = await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: [
                "devicectl", "device", "process", "launch",
                "--device", device.udid,
                "--timeout", "\(timeout)",
                bundleID,
            ],
            environment: env,
            timeout: TimeInterval(timeout + 10)
        )
        guard output.exitCode == 0 else {
            let tail = output.combinedOutput.split(separator: "\n").suffix(10).joined(separator: "\n")
            throw DeviceManagerError.commandFailed("远程启动失败（若手机处于锁屏状态，请先解锁后再启动）：\(tail)")
        }
    }

    public static func uninstallApp(
        device: PairedDevice,
        bundleID: String,
        developerDir: String,
        timeout: Int = 30
    ) async throws {
        let env = ProcessRunner.buildEnvironment(developerDir: developerDir)
        let output = await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: [
                "devicectl", "device", "uninstall", "app",
                "--device", device.udid,
                "--timeout", "\(timeout)",
                bundleID,
            ],
            environment: env,
            timeout: TimeInterval(timeout + 10)
        )
        guard output.exitCode == 0 else {
            let tail = output.combinedOutput.split(separator: "\n").suffix(10).joined(separator: "\n")
            throw DeviceManagerError.commandFailed("远程卸载失败：\(tail)")
        }
    }

    public static func installApp(
        device: PairedDevice,
        appBundleURL: URL,
        developerDir: String,
        timeout: Int = 180
    ) async throws {
        let env = ProcessRunner.buildEnvironment(developerDir: developerDir)
        let output = await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: [
                "devicectl", "device", "install", "app",
                "--device", device.udid,
                "--timeout", "\(timeout)",
                appBundleURL.path,
            ],
            environment: env,
            timeout: TimeInterval(timeout + 30)
        )
        guard output.exitCode == 0 else {
            let tail = output.combinedOutput.split(separator: "\n").suffix(20).joined(separator: "\n")
            throw DeviceManagerError.commandFailed("无线安装失败（exit \(output.exitCode)）：\n\(tail)")
        }
    }
}
