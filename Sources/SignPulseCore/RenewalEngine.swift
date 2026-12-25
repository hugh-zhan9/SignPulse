import Foundation

public struct RenewalResult: Sendable {
    public let outcome: LastOutcome
    public let record: AppRuntimeRecord
    public let message: String
}

public enum DesktopNotifier {
    public static func send(title: String, message: String) {
        let script = """
        on run argv
            display notification (item 2 of argv) with title (item 1 of argv)
        end run
        """
        _ = ProcessRunner.runSync(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script, title, message],
            timeout: 10
        )
    }
}

public enum RenewalDecision: Equatable, Sendable {
    case skipValid(remainingHours: Double, expiration: Date, source: String)
    case renew(reason: String)
}

public enum RenewalEngine {
    public static let freshProfileReuseHours: Double = 160.0
    public static let maxMinimumValidHours: Double = 156.0
    public static let waitingForDeviceRetryMinutes: Int = 5
    public static let warnUnreachableHours: Double = 24.0

    public static func minimumValidHours(for renewBeforeHours: Double) -> Double {
        min(max(renewBeforeHours + 24.0, 96.0), maxMinimumValidHours)
    }

    public static func nextCheckIntervalMinutes(
        baseIntervalMinutes: Int,
        apps: [ManagedAppConfig],
        records: [String: AppRuntimeRecord]
    ) -> Int {
        let clampedBase = max(5, baseIntervalMinutes)
        let hasWaiting = apps.contains { app in
            app.enabled && records[app.id.uuidString]?.lastOutcome == .waitingForDevice
        }
        return hasWaiting ? min(clampedBase, waitingForDeviceRetryMinutes) : clampedBase
    }

    public static func effectiveExpiration(
        record: AppRuntimeRecord,
        deviceUDID: String?,
        localProfiles: [ProfileMetadata]
    ) -> (date: Date, source: String)? {
        if let exp = record.expirationDate, record.lastInstalledAt != nil {
            return (exp, record.expirationSource ?? "已安装记录")
        }
        for profile in localProfiles {
            if let udid = deviceUDID, !profile.covers(deviceUDID: udid) {
                continue
            }
            return (profile.expirationDate, "本机描述文件 \(profile.path.lastPathComponent)")
        }
        if let exp = record.expirationDate {
            return (exp, record.expirationSource ?? "状态记录")
        }
        return nil
    }

    public static func decide(
        record: AppRuntimeRecord,
        deviceUDID: String?,
        localProfiles: [ProfileMetadata],
        renewBeforeHours: Double,
        force: Bool,
        now: Date = Date()
    ) -> RenewalDecision {
        if force {
            return .renew(reason: "用户手动触发强制续签")
        }
        guard let effective = effectiveExpiration(record: record, deviceUDID: deviceUDID, localProfiles: localProfiles) else {
            return .renew(reason: "尚无有效签名记录")
        }
        let remainingHours = effective.date.timeIntervalSince(now) / 3600.0
        if remainingHours >= renewBeforeHours {
            return .skipValid(remainingHours: remainingHours, expiration: effective.date, source: effective.source)
        }
        return .renew(reason: String(format: "剩余 %.1f 小时（低于 %.0f 小时阈值）", remainingHours, renewBeforeHours))
    }

    public static func renewApp(
        app: ManagedAppConfig,
        existingRecord: AppRuntimeRecord,
        settings: GlobalSettings,
        store: StateStore,
        pairedDevices: [PairedDevice],
        force: Bool,
        onPhaseChange: @Sendable (RenewalPhase, String) -> Void,
        onLog: @Sendable (RenewalLogEntry.Level, String) -> Void
    ) async -> RenewalResult {
        let now = Date()
        var record = existingRecord
        record.lastCheckedAt = now

        let projectURL = URL(fileURLWithPath: (app.projectPath as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: projectURL.path) else {
            let err = "找不到 Xcode 工程：\(projectURL.path)"
            record.lastOutcome = .failed
            record.lastError = err
            record.lastMessage = err
            onLog(.error, err)
            return RenewalResult(outcome: .failed, record: record, message: err)
        }

        guard !app.teamID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let err = "未配置 Apple Development Team ID"
            record.lastOutcome = .failed
            record.lastError = err
            record.lastMessage = err
            onLog(.error, err)
            return RenewalResult(outcome: .failed, record: record, message: err)
        }

        let targetDevice: PairedDevice
        do {
            targetDevice = try DeviceManager.resolveTargetDevice(
                preferredUDID: app.deviceUDID,
                fallbackDefaultUDID: settings.defaultDeviceUDID,
                devices: pairedDevices
            )
        } catch {
            let err = error.localizedDescription
            record.lastOutcome = .failed
            record.lastError = err
            record.lastMessage = err
            onLog(.error, err)
            return RenewalResult(outcome: .failed, record: record, message: err)
        }

        record.deviceUDID = targetDevice.udid
        record.deviceName = targetDevice.name

        let localProfiles = ProfileInspector.findMatchingProfiles(teamID: app.teamID, bundleID: app.bundleID)
        let decision = decide(
            record: record,
            deviceUDID: targetDevice.udid,
            localProfiles: localProfiles,
            renewBeforeHours: settings.renewBeforeHours,
            force: force,
            now: now
        )

        switch decision {
        case let .skipValid(remainingHours, expiration, source):
            record.expirationDate = expiration
            record.expirationSource = source
            record.lastOutcome = .skippedValid
            record.lastError = nil
            let msg = String(format: "签名有效（剩余 %.1f 小时），无需续签", remainingHours)
            record.lastMessage = msg
            onLog(.info, msg)
            return RenewalResult(outcome: .skippedValid, record: record, message: msg)

        case let .renew(reason):
            onLog(.info, "准备续签：\(reason)")
        }

        onPhaseChange(.checkingDevice, "正在探测 \(targetDevice.name) 无线连接…")
        let reachability = await DeviceManager.probeReachability(
            device: targetDevice,
            bundleID: app.bundleID,
            developerDir: settings.developerDir
        )
        guard reachability.reachable else {
            let msg = "\(targetDevice.name) 暂不可达（\(reachability.detail)），等待下次同 Wi-Fi 自动重试"
            record.lastOutcome = .waitingForDevice
            record.lastError = nil
            record.lastMessage = msg
            onLog(.warning, msg)
            return RenewalResult(outcome: .waitingForDevice, record: record, message: msg)
        }

        onLog(.info, "\(targetDevice.name) 无线在线，开始刷新描述文件与增量构建…")
        onPhaseChange(.building, "正在刷新签名并增量编译…")

        let currentProfiles = ProfileInspector.findMatchingProfiles(teamID: app.teamID, bundleID: app.bundleID)
        let reusableProfile: ProfileMetadata? = force ? nil : currentProfiles.first(where: { profile in
            let remainH = profile.expirationDate.timeIntervalSinceNow / 3600.0
            return remainH >= freshProfileReuseHours && profile.covers(deviceUDID: targetDevice.udid)
        })

        var movedProfiles: [(original: URL, backup: URL)] = []
        var backupDir: URL?

        defer {
            if let backupDir {
                try? FileManager.default.removeItem(at: backupDir)
            }
        }

        let builtAppURL: URL
        let embeddedProfile: ProfileMetadata

        do {
            if let reusableProfile {
                onLog(.info, "复用刚签发的新描述文件 \(reusableProfile.path.lastPathComponent)")
            } else if !currentProfiles.isEmpty {
                let tmpDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("signpulse-backup-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                backupDir = tmpDir
                for profile in currentProfiles {
                    let backupURL = tmpDir.appendingPathComponent(profile.path.lastPathComponent)
                    try FileManager.default.moveItem(at: profile.path, to: backupURL)
                    movedProfiles.append((profile.path, backupURL))
                }
                onLog(.info, "已临时移出 \(movedProfiles.count) 份旧描述文件以强制拉取全新 7 天签名")
            }

            let derivedData = store.derivedDataURL(for: app)
            let sourcePackages = store.sourcePackagesURL(for: app)
            builtAppURL = try await buildSignedApp(
                app: app,
                projectURL: projectURL,
                derivedDataURL: derivedData,
                sourcePackagesURL: sourcePackages,
                developerDir: settings.developerDir
            )

            let embeddedURL = builtAppURL.appendingPathComponent("embedded.mobileprovision")
            guard let parsed = ProfileInspector.parseProfile(at: embeddedURL) else {
                throw DeviceManagerError.commandFailed("无法解析产物中的 embedded.mobileprovision")
            }
            let expectedAppID = "\(app.teamID).\(app.bundleID)"
            guard parsed.applicationIdentifier == expectedAppID else {
                throw DeviceManagerError.commandFailed("嵌入签名 App ID 不匹配：期望 \(expectedAppID)，实际 \(parsed.applicationIdentifier)")
            }
            guard parsed.covers(deviceUDID: targetDevice.udid) else {
                throw DeviceManagerError.commandFailed("新描述文件未包含目标设备 UDID：\(targetDevice.udid)")
            }
            let minValidHours = Self.minimumValidHours(for: settings.renewBeforeHours)
            let newRemainingHours = parsed.expirationDate.timeIntervalSinceNow / 3600.0
            guard newRemainingHours >= minValidHours else {
                throw DeviceManagerError.commandFailed(
                    String(format: "新签名剩余有效期仅 %.1f 小时（低于 %.0f 小时），判定未成功续期", newRemainingHours, minValidHours)
                )
            }
            embeddedProfile = parsed
            onLog(.info, String(format: "新签名校验通过（剩余 %.2f 天，profile=%@）", newRemainingHours / 24.0, parsed.uuid))
        } catch {
            restoreProfiles(movedProfiles)
            if !movedProfiles.isEmpty {
                onLog(.warning, "构建或签名校验失败，已还原原有描述文件")
            }
            let err = error.localizedDescription
            record.lastOutcome = .failed
            record.lastError = err
            record.lastMessage = "续签编译失败"
            onLog(.error, err)
            return RenewalResult(outcome: .failed, record: record, message: err)
        }

        onPhaseChange(.installing, "正在无线覆盖安装到 \(targetDevice.name)…")
        do {
            try await DeviceManager.installApp(
                device: targetDevice,
                appBundleURL: builtAppURL,
                developerDir: settings.developerDir
            )
        } catch {
            let err = error.localizedDescription
            record.lastOutcome = .failed
            record.lastError = err
            record.lastMessage = "新签名已签出，但无线安装失败，将在下次重试"
            onLog(.error, err)
            return RenewalResult(outcome: .failed, record: record, message: err)
        }

        let installedAt = Date()
        record.profileUUID = embeddedProfile.uuid
        record.creationDate = embeddedProfile.creationDate
        record.expirationDate = embeddedProfile.expirationDate
        record.lastInstalledAt = installedAt
        record.lastOutcome = .succeeded
        record.lastError = nil
        record.expirationSource = "已安装记录"

        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        let msg = "已无线续签并安装到 \(targetDevice.name)，新有效期至 \(fmt.string(from: embeddedProfile.expirationDate))"
        record.lastMessage = msg
        onLog(.success, msg)
        return RenewalResult(outcome: .succeeded, record: record, message: msg)
    }

    public static func restoreProfiles(_ moved: [(original: URL, backup: URL)]) {
        let fm = FileManager.default
        for item in moved where fm.fileExists(atPath: item.backup.path) {
            try? fm.createDirectory(at: item.original.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: item.original.path) {
                try? fm.removeItem(at: item.original)
            }
            try? fm.moveItem(at: item.backup, to: item.original)
        }
    }

    private static func buildSignedApp(
        app: ManagedAppConfig,
        projectURL: URL,
        derivedDataURL: URL,
        sourcePackagesURL: URL,
        developerDir: String
    ) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: sourcePackagesURL, withIntermediateDirectories: true)
        let productsDir = derivedDataURL.appendingPathComponent("Build/Products/\(app.configuration)-iphoneos", isDirectory: true)
        let expectedAppURL = productsDir.appendingPathComponent("\(app.scheme).app", isDirectory: true)

        // Delete only embedded.mobileprovision so incremental Swift/object builds remain cached
        // while ProcessProductPackaging & CodeSign always embed the freshly issued profile.
        let staleEmbedded = expectedAppURL.appendingPathComponent("embedded.mobileprovision")
        if fm.fileExists(atPath: staleEmbedded.path) {
            try? fm.removeItem(at: staleEmbedded)
        }

        let env = ProcessRunner.buildEnvironment(developerDir: developerDir)
        let output = await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: [
                "xcodebuild",
                "-project", projectURL.path,
                "-scheme", app.scheme,
                "-configuration", app.configuration,
                "-sdk", "iphoneos",
                "-destination", "generic/platform=iOS",
                "-derivedDataPath", derivedDataURL.path,
                "-clonedSourcePackagesDirPath", sourcePackagesURL.path,
                "-allowProvisioningUpdates",
                "DEVELOPMENT_TEAM=\(app.teamID)",
                "PRODUCT_BUNDLE_IDENTIFIER=\(app.bundleID)",
                "build",
            ],
            environment: env,
            timeout: 900
        )

        guard output.exitCode == 0 else {
            let tail = output.combinedOutput.split(separator: "\n").suffix(30).joined(separator: "\n")
            throw DeviceManagerError.commandFailed("xcodebuild 编译/签名失败（exit \(output.exitCode)）：\n\(tail)")
        }

        if fm.fileExists(atPath: expectedAppURL.path) {
            return expectedAppURL
        }
        if let items = try? fm.contentsOfDirectory(at: productsDir, includingPropertiesForKeys: nil) {
            let apps = items.filter { $0.pathExtension == "app" }
            if apps.count == 1, let single = apps.first {
                return single
            }
        }
        throw DeviceManagerError.commandFailed("构建完成但未找到产物：\(expectedAppURL.path)")
    }
}
