import AppKit
import SignPulseCore
import SwiftUI

struct SettingsAndLogsWindowView: View {
    @Bindable var model: AppModel
    @State private var appPendingUninstall: InstalledDeveloperApp?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $model.settingsTab) {
                    ForEach(AppModel.SettingsTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                if model.settingsTab == .inspector {
                    Button {
                        Task { await model.refreshInspectorData(probeDevice: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("刷新设备、证书与描述文件")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()

            switch model.settingsTab {
            case .inspector:
                inspectorView
            case .general:
                generalSettingsView
            case .logs:
                logsView
            }
        }
        .frame(width: 660, height: 520)
        .onAppear {
            Task { await model.refreshInspectorData(probeDevice: true) }
        }
        .alert(
            "确认从手机卸载？",
            isPresented: Binding(
                get: { appPendingUninstall != nil },
                set: { if !$0 { appPendingUninstall = nil } }
            ),
            presenting: appPendingUninstall
        ) { item in
            Button("取消", role: .cancel) {}
            Button("卸载 \(item.name)", role: .destructive) {
                model.uninstallAppFromDevice(bundleID: item.bundleIdentifier, displayName: item.name)
            }
        } message: { item in
            Text("将从 \(model.primaryDevice?.name ?? "手机") 卸载「\(item.name)」（\(item.bundleIdentifier)）并清除该 App 在手机上的本地数据，以释放免费个人账号的 3 App 名额。")
        }
    }

    // MARK: - Device & Signing Inspector

    private var inspectorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Live Daemon Heartbeat Banner
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SignPulse 后台守护运行中")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("启动于 \(Self.timeFormatter.string(from: model.startedAt)) · \(model.lastCheckSummaryText) · \(model.nextCheckCountdownText)\(model.isFastRetryingForDevice ? "（手机离线快速重试中）" : "")")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(11)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.green.opacity(0.22), lineWidth: 1)
                )

                if let notice = model.inspectorNotice, !notice.isEmpty {
                    HStack {
                        Text(notice)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Spacer()
                        Button("关闭") { model.inspectorNotice = nil }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }

                // Section 1: Installed Developer Apps on Device
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(
                            "手机已装自签应用（\(model.primaryDevice?.name ?? "未连接")）",
                            systemImage: "iphone.gen3"
                        )
                        .font(.system(size: 13, weight: .semibold))

                        Spacer()

                        let count = model.primaryInstalledDeveloperApps.count
                        Text("占用 \(count) / 3 个免费名额")
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(count >= 3 ? .orange : .secondary)
                    }

                    if model.primaryReachability?.reachable != true {
                        Text("设备当前未连入同一 Wi-Fi，连入后点右上角刷新即可查看手机上全部自签 App。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    } else if model.primaryInstalledDeveloperApps.isEmpty {
                        Text("未在设备上检测到个人自签应用。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(10)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(model.primaryInstalledDeveloperApps) { item in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 6) {
                                            Text(item.name)
                                                .font(.system(size: 12.5, weight: .medium))
                                            if !item.version.isEmpty {
                                                Text("v\(item.version)")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.secondary)
                                            }
                                            if model.config.apps.contains(where: { $0.bundleID == item.bundleIdentifier }) {
                                                Text("已托管")
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(.green)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.green.opacity(0.12), in: Capsule())
                                            }
                                        }
                                        Text(item.bundleIdentifier)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Button("启动") {
                                        model.launchAppOnDevice(bundleID: item.bundleIdentifier, displayName: item.name)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)

                                    Button("卸载") {
                                        appPendingUninstall = item
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .tint(.red)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }

                // Section 2: Signing Certificates
                VStack(alignment: .leading, spacing: 8) {
                    Label("本机代码签名证书（Keychain）", systemImage: "key.fill")
                        .font(.system(size: 13, weight: .semibold))

                    if model.signingCertificates.isEmpty {
                        Text("未发现有效的代码签名证书，请在 Xcode → Settings → Accounts 中登录 Apple ID。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(10)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(model.signingCertificates) { cert in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cert.commonName)
                                            .font(.system(size: 12, weight: .medium))
                                        Text("SHA-1: \(cert.sha1.prefix(16))…")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if let exp = cert.expirationDate {
                                        Text("有效期至 \(Self.dayFormatter.string(from: exp))")
                                            .font(.system(size: 11))
                                            .foregroundStyle(exp.timeIntervalSinceNow < 30 * 86400 ? .orange : .secondary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }

                // Section 3: Local Provisioning Profiles
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("本机描述文件（\(model.allLocalProfiles.count) 份）", systemImage: "doc.badge.gearshape")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        let expiredCount = model.allLocalProfiles.filter { $0.expirationDate <= model.now }.count
                        Button("清理已过期（\(expiredCount)）") {
                            model.pruneExpiredProfiles()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(expiredCount == 0)
                    }

                    if model.allLocalProfiles.isEmpty {
                        Text("本机目录中暂无 .mobileprovision 描述文件。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(10)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(model.allLocalProfiles, id: \.uuid) { prof in
                                let expired = prof.expirationDate <= model.now
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(prof.applicationIdentifier)
                                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        Text(prof.path.lastPathComponent)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(HealthEvaluator.formatRemaining(expirationDate: prof.expirationDate, now: model.now))
                                        .font(.system(size: 11, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(expired ? .red : .green)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - General Settings

    private var generalSettingsView: some View {
        Form {
            Section("后台常驻与展示") {
                Toggle(
                    "登录 Mac 时自动后台常驻（LaunchAgent）",
                    isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    )
                )

                Toggle(
                    "菜单栏图标旁显示最短剩余天数",
                    isOn: Binding(
                        get: { model.config.settings.showDaysInMenuBar },
                        set: { value in model.updateSettings { $0.showDaysInMenuBar = value } }
                    )
                )

                Toggle(
                    "续签成功 / 临期离网 / 失败时发送桌面通知",
                    isOn: Binding(
                        get: { model.config.settings.notificationsEnabled },
                        set: { value in model.updateSettings { $0.notificationsEnabled = value } }
                    )
                )
            }

            Section {
                Picker(
                    "提前续签窗口",
                    selection: Binding(
                        get: { Int(model.config.settings.renewBeforeHours) },
                        set: { value in model.updateSettings { $0.renewBeforeHours = Double(value) } }
                    )
                ) {
                    Text("每天同 Wi-Fi 自动续回 7 天（满 24 小时，推荐）").tag(144)
                    Text("到期前 72 小时（第 4 天）").tag(72)
                    Text("到期前 48 小时（第 5 天）").tag(48)
                    Text("到期前 36 小时").tag(36)
                    Text("到期前 24 小时（第 6 天）").tag(24)
                }

                Picker(
                    "后台巡检间隔",
                    selection: Binding(
                        get: { model.config.settings.checkIntervalMinutes },
                        set: { value in model.updateSettings { $0.checkIntervalMinutes = value } }
                    )
                ) {
                    Text("每 5 分钟").tag(5)
                    Text("每 15 分钟（推荐）").tag(15)
                    Text("每 30 分钟").tag(30)
                    Text("每 60 分钟").tag(60)
                    Text("每 120 分钟").tag(120)
                }

                Picker(
                    "默认目标设备",
                    selection: Binding(
                        get: { model.config.settings.defaultDeviceUDID ?? "" },
                        set: { value in model.updateSettings { $0.defaultDeviceUDID = value.isEmpty ? nil : value } }
                    )
                ) {
                    Text("自动识别唯一已配对 iPhone").tag("")
                    ForEach(model.pairedDevices.filter(\.isPhysicalPairedIOS)) { dev in
                        Text("\(dev.name)（\(dev.udid)）").tag(dev.udid)
                    }
                }
            } header: {
                Text("续签策略")
            } footer: {
                Text("存在待续签应用且手机暂不在同一 Wi-Fi 时，会自动加速至每 5 分钟重试一次，连回后即自动无线续签。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("工具链与数据目录") {
                TextField(
                    "DEVELOPER_DIR",
                    text: Binding(
                        get: { model.config.settings.developerDir },
                        set: { value in model.updateSettings { $0.developerDir = value } }
                    )
                )
                .font(.system(.body, design: .monospaced))

                HStack(spacing: 10) {
                    Button("打开配置目录") {
                        NSWorkspace.shared.open(model.store.baseDirectory)
                    }
                    Button("打开日志文件") {
                        if FileManager.default.fileExists(atPath: model.store.logFileURL.path) {
                            NSWorkspace.shared.activateFileViewerSelecting([model.store.logFileURL])
                        } else {
                            NSWorkspace.shared.open(model.store.logFileURL.deletingLastPathComponent())
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Logs View

    private var logsView: some View {
        let filteredLogs = model.state.recentLogs.reversed().filter { entry in
            guard let filterID = model.selectedLogFilterAppID else { return true }
            return entry.appID == filterID
        }

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("筛选应用", selection: $model.selectedLogFilterAppID) {
                    Text("全部日志").tag(UUID?.none)
                    ForEach(model.config.apps) { app in
                        Text(app.displayName).tag(UUID?.some(app.id))
                    }
                }
                .frame(width: 220)

                Spacer()

                Button("复制日志") {
                    let text = filteredLogs.reversed().map { formatLogLine($0) }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .controlSize(.small)

                Button("清空") {
                    model.clearLogs()
                }
                .controlSize(.small)
                .disabled(model.state.recentLogs.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            Divider()

            if filteredLogs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("暂无日志记录")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filteredLogs) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(Self.timeFormatter.string(from: entry.timestamp))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 112, alignment: .leading)

                                Text(entry.appName)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(color(for: entry.level))
                                    .frame(width: 68, alignment: .leading)
                                    .lineLimit(1)

                                Text(entry.message)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(entry.level == .error ? .red : .primary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 8)
                            .background(
                                entry.level == .error
                                    ? Color.red.opacity(0.08)
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func color(for level: RenewalLogEntry.Level) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func formatLogLine(_ entry: RenewalLogEntry) -> String {
        "[\(Self.timeFormatter.string(from: entry.timestamp))] [\(entry.level.rawValue.uppercased())] [\(entry.appName)] \(entry.message)"
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
