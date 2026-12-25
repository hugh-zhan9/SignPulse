import AppKit
import SignPulseCore
import SwiftUI

struct PopoverDashboardView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider().opacity(0.6)
            deviceStatusStrip
            Divider().opacity(0.6)
            appsSection
            Divider().opacity(0.6)
            footerBar
        }
        .frame(width: 404)
        .background(.ultraThinMaterial)
        .onAppear {
            Task { await model.refreshReachabilityIfStale() }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(statusColor(for: model.overallHealth).opacity(0.16))
                    .frame(width: 30, height: 30)
                Image(systemName: headerSymbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statusColor(for: model.overallHealth))
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("SignPulse")
                        .font(.system(size: 14, weight: .semibold))
                    Text(overallSummaryLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(statusColor(for: model.overallHealth))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(statusColor(for: model.overallHealth).opacity(0.12), in: Capsule())
                }
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.isFastRetryingForDevice ? Color.orange : Color.green)
                        .frame(width: 5.5, height: 5.5)
                    Text("\(model.isFastRetryingForDevice ? "等待同 Wi-Fi" : "守护运行中") · \(model.lastCheckSummaryText) · \(model.nextCheckCountdownText)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Spacer()

            Button {
                Task { await model.refreshDevices(probeReachability: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .rotationEffect(.degrees(model.isRefreshingDevices ? 360 : 0))
                    .animation(
                        model.isRefreshingDevices ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                        value: model.isRefreshingDevices
                    )
            }
            .buttonStyle(.borderless)
            .help("刷新设备在线状态")
            .disabled(model.isRefreshingDevices)

            Button {
                openEditor(for: nil)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.borderless)
            .help("添加 Xcode iOS 项目")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Device Strip

    private var deviceStatusStrip: some View {
        HStack(spacing: 8) {
            let reach = model.primaryReachability
            let dotColor: Color = {
                if model.isRefreshingDevices && reach == nil { return .blue }
                guard let reach else { return .secondary }
                return reach.reachable ? .green : .orange
            }()

            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)

            if let dev = model.primaryDevice {
                Text(dev.name)
                    .font(.system(size: 11.5, weight: .medium))
                Text(reach?.reachable == true ? "Wi-Fi 在线" : (reach == nil ? "待探测" : "等待同 Wi-Fi"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("未检测到已配对 iPhone")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            let installedDevCount = model.primaryInstalledDeveloperApps.count
            let activeCount = model.config.apps.filter(\.enabled).count
            let slotCount = max(installedDevCount, activeCount)
            Text("自签槽位 \(slotCount)/3")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(slotCount >= 3 ? .orange : .secondary)
                .help("免费个人 Apple ID 同一设备最多同时激活 3 个侧载 App；点击底部「控制台」可查看设备已装列表并管理")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.025))
    }

    // MARK: - Apps List

    private var appsSection: some View {
        Group {
            if model.config.apps.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.config.apps) { app in
                            AppStatusCard(
                                app: app,
                                model: model,
                                onEdit: { openEditor(for: app.id) },
                                onOpenLogs: { openSettings(tab: .logs, filterAppID: app.id) }
                            )
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: 360)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text("尚未添加需要自动续签的 iOS 项目")
                .font(.system(size: 13, weight: .medium))
            Text("选择本地的 .xcodeproj 工程即可自动识别 Bundle ID 与签名状态。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("添加第一个项目") {
                openEditor(for: nil)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                Task { await model.checkAllDueApps(reason: "手动检查", refreshReachability: true) }
            } label: {
                Label("全部检查", systemImage: "bolt.shield")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isRunningCheckAll || model.config.apps.isEmpty)

            Button {
                openSettings(tab: .inspector, filterAppID: nil)
            } label: {
                Label("控制台", systemImage: "macwindow.on.rectangle")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)

            Button {
                openSettings(tab: .logs, filterAppID: nil)
            } label: {
                Label("日志", systemImage: "doc.plaintext")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)

            Spacer()

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Helpers

    private var headerSymbol: String {
        if model.anyRenewing { return "arrow.triangle.2.circlepath" }
        switch model.overallHealth {
        case .healthy: return "checkmark.seal.fill"
        case .renewing: return "arrow.triangle.2.circlepath"
        case .dueSoon: return "clock.badge.exclamationmark"
        case .critical: return "exclamationmark.triangle.fill"
        }
    }

    private var overallSummaryLabel: String {
        if model.anyRenewing { return "续签中" }
        if model.config.apps.isEmpty { return "未配置" }
        switch model.overallHealth {
        case .healthy: return "全部正常"
        case .renewing: return "续签中"
        case .dueSoon: return "待续签"
        case .critical: return "需关注"
        }
    }

    private func openEditor(for appID: UUID?) {
        model.editingAppID = appID
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "app-editor")
    }

    private func openSettings(tab: AppModel.SettingsTab, filterAppID: UUID?) {
        model.settingsTab = tab
        model.selectedLogFilterAppID = filterAppID
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "settings-logs")
    }
}

private struct AppStatusCard: View {
    let app: ManagedAppConfig
    let model: AppModel
    let onEdit: () -> Void
    let onOpenLogs: () -> Void

    var body: some View {
        let record = model.record(for: app)
        let phase = model.phase(for: app)
        let isQueued = model.queuedAppIDs.contains(app.id)
        let health = model.health(for: app)
        let accent = app.enabled ? statusColor(for: health) : Color.secondary
        let fraction = HealthEvaluator.progressFraction(expirationDate: record.expirationDate, now: model.now)

        VStack(alignment: .leading, spacing: 8) {
            // Top row: Name + Bundle ID + Countdown Badge
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(app.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(app.enabled ? .primary : .secondary)
                        if !app.enabled {
                            Text("已暂停")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                    }
                    Text(app.bundleID)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if phase != .idle {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(phaseLabel(phase))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.blue)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.12), in: Capsule())
                } else if isQueued {
                    Text("排队中")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                } else {
                    Text(HealthEvaluator.formatRemaining(expirationDate: record.expirationDate, now: model.now))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.12), in: Capsule())
                }
            }

            // Middle row: 7-day progress bar
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(accent.gradient)
                            .frame(width: max(4, proxy.size.width * fraction))
                    }
                }
                .frame(height: 5)

                HStack {
                    if let exp = record.expirationDate {
                        Text("到期：\(Self.shortDateFormatter.string(from: exp))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚未记录签名到期时间")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let installed = record.lastInstalledAt {
                        Text("上次续签 \(Self.shortDateFormatter.string(from: installed))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Bottom row: Live status / Error + Actions
            HStack(spacing: 8) {
                statusFooterText(phase: phase, record: record)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Button {
                    model.renewNow(appID: app.id, force: true)
                } label: {
                    Text("立即续签")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(phase != .idle || isQueued)

                Menu {
                    Button("在手机上启动应用") {
                        model.launchAppOnDevice(
                            bundleID: app.bundleID,
                            displayName: app.displayName,
                            preferredDeviceUDID: app.deviceUDID
                        )
                    }
                    Button("编辑项目配置…", action: onEdit)
                    Button("查看此应用日志…", action: onOpenLogs)
                    Divider()
                    Button(app.enabled ? "暂停自动续签" : "恢复自动续签") {
                        model.toggleAppEnabled(id: app.id)
                    }
                    Button("移出托管列表", role: .destructive) {
                        model.removeApp(id: app.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    health == .critical && app.enabled ? Color.red.opacity(0.35) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private func statusFooterText(phase: RenewalPhase, record: AppRuntimeRecord) -> some View {
        if let live = model.liveMessages[app.id], phase != .idle {
            Text(live)
                .font(.system(size: 10.5))
                .foregroundStyle(.blue)
        } else if record.lastOutcome == .failed, let err = record.lastError {
            Button(action: onOpenLogs) {
                HStack(spacing: 3) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 10))
                    Text(err.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .help("点击查看详细日志")
        } else if record.lastOutcome == .waitingForDevice {
            Text("等待 \(model.deviceName(for: app)) 连入同一 Wi-Fi…")
                .font(.system(size: 10.5))
                .foregroundStyle(.orange)
        } else {
            Text("目标设备：\(model.deviceName(for: app))")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    private func phaseLabel(_ phase: RenewalPhase) -> String {
        switch phase {
        case .idle: return ""
        case .checkingDevice: return "探测设备"
        case .building: return "编译签名"
        case .installing: return "无线安装"
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}

func statusColor(for health: SignatureHealth) -> Color {
    switch health {
    case .healthy: return .green
    case .renewing: return .blue
    case .dueSoon: return .orange
    case .critical: return .red
    }
}
