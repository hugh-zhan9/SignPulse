import AppKit
import Foundation
import Network
import Observation
import SignPulseCore

@MainActor
@Observable
final class AppModel {
    let store: StateStore

    var config: SignPulseConfig
    var state: SignPulseState
    var pairedDevices: [PairedDevice] = []
    var reachabilityByUDID: [String: DeviceReachability] = [:]
    var phases: [UUID: RenewalPhase] = [:]
    var liveMessages: [UUID: String] = [:]
    var queuedAppIDs: Set<UUID> = []
    var isRefreshingDevices = false
    var isRunningCheckAll = false
    var lastCheckAllAt: Date?
    var nextCheckAt: Date?
    let startedAt: Date = Date()
    var now: Date = Date()
    var launchAtLogin: Bool = LaunchAtLoginManager.isEnabled
    var allLocalProfiles: [ProfileMetadata] = []
    var signingCertificates: [SigningCertificateInfo] = []
    var inspectorNotice: String?

    // Editor window state
    var editingAppID: UUID? = nil
    var settingsTab: SettingsTab = .inspector
    var selectedLogFilterAppID: UUID? = nil

    enum SettingsTab: String, CaseIterable, Identifiable {
        case inspector = "设备与签名"
        case general = "偏好设置"
        case logs = "运行日志"
        var id: String { rawValue }
    }

    private var schedulerTask: Task<Void, Never>?
    private var scheduledIntervalMinutes: Int = 0
    private var clockTask: Task<Void, Never>?
    private var activeQueueTask: Task<Void, Never>?
    private var pendingJobs: [(appID: UUID, force: Bool)] = []
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "dev.signpulse.app.netmonitor")
    private var networkDebounceTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var lastNetworkSatisfied: Bool?

    init(store: StateStore = StateStore()) {
        self.store = store
        self.config = store.loadConfig()
        self.state = store.loadState()
        syncMissingLocalProfiles()
        startBackgroundServices()
    }

    // MARK: - Computed Status

    var primaryDevice: PairedDevice? {
        if let defaultUDID = config.settings.defaultDeviceUDID,
           let matched = pairedDevices.first(where: { $0.udid == defaultUDID })
        {
            return matched
        }
        return pairedDevices.first(where: \.isPhysicalPairedIOS) ?? pairedDevices.first
    }

    var primaryReachability: DeviceReachability? {
        guard let dev = primaryDevice else { return nil }
        return reachabilityByUDID[dev.udid]
    }

    var effectiveLastCheckAt: Date? {
        lastCheckAllAt ?? state.records.values.compactMap(\.lastCheckedAt).max()
    }

    var activeCheckIntervalMinutes: Int {
        RenewalEngine.nextCheckIntervalMinutes(
            baseIntervalMinutes: config.settings.checkIntervalMinutes,
            apps: config.apps,
            records: state.records
        )
    }

    var isFastRetryingForDevice: Bool {
        activeCheckIntervalMinutes < max(5, config.settings.checkIntervalMinutes)
    }

    var overallHealth: SignatureHealth {
        let enabledApps = config.apps.filter(\.enabled)
        guard !enabledApps.isEmpty else { return .healthy }
        return enabledApps
            .map { health(for: $0) }
            .max() ?? .healthy
    }

    var soonestExpirationDate: Date? {
        config.apps
            .filter(\.enabled)
            .compactMap { state.record(for: $0.id).expirationDate }
            .min()
    }

    var anyRenewing: Bool {
        phases.values.contains { $0 != .idle }
    }

    func health(for app: ManagedAppConfig) -> SignatureHealth {
        HealthEvaluator.evaluate(
            enabled: app.enabled,
            phase: phases[app.id] ?? .idle,
            record: state.record(for: app.id),
            renewBeforeHours: config.settings.renewBeforeHours,
            now: now
        )
    }

    func record(for app: ManagedAppConfig) -> AppRuntimeRecord {
        state.record(for: app.id)
    }

    func phase(for app: ManagedAppConfig) -> RenewalPhase {
        phases[app.id] ?? .idle
    }

    func deviceName(for app: ManagedAppConfig) -> String {
        if let udid = app.deviceUDID ?? config.settings.defaultDeviceUDID,
           let dev = pairedDevices.first(where: { $0.udid == udid })
        {
            return dev.name
        }
        if let cached = state.record(for: app.id).deviceName {
            return cached
        }
        return primaryDevice?.name ?? "未检测到设备"
    }

    // MARK: - Lifecycle & Background Watchers

    func startBackgroundServices() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.now = Date()
            }
        }

        setupWakeObserver()
        setupNetworkMonitor()
        restartScheduler()

        Task { [weak self] in
            await self?.refreshDevices(probeReachability: true)
            await self?.checkAllDueApps(reason: "启动检查")
        }
    }

    func restartScheduler() {
        schedulerTask?.cancel()
        let minutes = activeCheckIntervalMinutes
        scheduledIntervalMinutes = minutes
        nextCheckAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        schedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled else { break }
                await self?.checkAllDueApps(reason: "定时巡检", refreshReachability: true)
                guard !Task.isCancelled, let self else { break }
                if self.activeCheckIntervalMinutes != minutes {
                    self.restartScheduler()
                    break
                }
                self.nextCheckAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
            }
        }
    }

    private func syncSchedulerInterval() {
        if activeCheckIntervalMinutes != scheduledIntervalMinutes {
            restartScheduler()
        }
    }

    private func setupWakeObserver() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let self else { return }
                self.now = Date()
                self.appendLog(appID: nil, appName: "系统", level: .info, message: "检测到 Mac 从休眠唤醒，执行状态检查")
                await self.refreshDevices(probeReachability: true)
                await self.checkAllDueApps(reason: "唤醒检查")
            }
        }
    }

    private func setupNetworkMonitor() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            Task { @MainActor [weak self] in
                guard let self else { return }
                let previous = self.lastNetworkSatisfied
                self.lastNetworkSatisfied = satisfied
                guard previous == false && satisfied else { return }
                self.networkDebounceTask?.cancel()
                self.networkDebounceTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled, let self else { return }
                    self.now = Date()
                    let hasDue = self.config.apps.contains { app in
                        guard app.enabled else { return false }
                        let h = self.health(for: app)
                        return h == .dueSoon || h == .critical || self.state.record(for: app.id).lastOutcome == .waitingForDevice
                    }
                    await self.refreshDevices(probeReachability: true)
                    if hasDue {
                        self.appendLog(appID: nil, appName: "网络", level: .info, message: "检测到局域网已恢复且存在待续签应用，自动触发检查")
                        await self.checkAllDueApps(reason: "网络恢复")
                    }
                }
            }
        }
        monitor.start(queue: pathQueue)
        pathMonitor = monitor
    }

    // MARK: - Device Probing

    func refreshReachabilityIfStale(maxAgeSeconds: TimeInterval = 120) async {
        now = Date()
        if let reach = primaryReachability, Date().timeIntervalSince(reach.checkedAt) <= maxAgeSeconds {
            return
        }
        await refreshDevices(probeReachability: true)
    }

    func refreshDevices(probeReachability: Bool) async {
        guard !isRefreshingDevices else { return }
        isRefreshingDevices = true
        defer { isRefreshingDevices = false }

        do {
            let devices = try await DeviceManager.listPairedDevices(developerDir: config.settings.developerDir)
            pairedDevices = devices
            if config.settings.defaultDeviceUDID == nil,
               let single = devices.filter(\.isPhysicalPairedIOS).first,
               devices.filter(\.isPhysicalPairedIOS).count == 1
            {
                config.settings.defaultDeviceUDID = single.udid
                persistConfig()
            }

            guard probeReachability else { return }
            let targetUDIDs = Set(
                config.apps.compactMap { $0.deviceUDID ?? config.settings.defaultDeviceUDID }
                    + (primaryDevice.map { [$0.udid] } ?? [])
            )
            let targets = devices.filter { targetUDIDs.contains($0.udid) }
            for device in targets {
                let reach = await DeviceManager.probeReachability(
                    device: device,
                    bundleID: nil,
                    developerDir: config.settings.developerDir
                )
                reachabilityByUDID[device.udid] = reach
            }
        } catch {
            appendLog(appID: nil, appName: "设备", level: .warning, message: error.localizedDescription)
        }
    }

    // MARK: - Renewal Scheduling (Serialized Queue)

    func checkAllDueApps(reason: String, refreshReachability: Bool = false) async {
        now = Date()
        guard !isRunningCheckAll else { return }
        isRunningCheckAll = true
        lastCheckAllAt = now
        defer { isRunningCheckAll = false }

        if pairedDevices.isEmpty {
            await refreshDevices(probeReachability: false)
        }
        syncMissingLocalProfiles()

        let enabledApps = config.apps.filter(\.enabled)
        var queuedCount = 0
        for app in enabledApps {
            let rec = state.record(for: app.id)
            let localProfiles = ProfileInspector.findMatchingProfiles(teamID: app.teamID, bundleID: app.bundleID)
            let targetUDID = app.deviceUDID ?? config.settings.defaultDeviceUDID ?? primaryDevice?.udid
            let decision = RenewalEngine.decide(
                record: rec,
                deviceUDID: targetUDID,
                localProfiles: localProfiles,
                renewBeforeHours: config.settings.renewBeforeHours,
                force: false,
                now: Date()
            )
            switch decision {
            case let .skipValid(_, expiration, source):
                var updated = rec
                updated.lastCheckedAt = Date()
                if updated.expirationDate == nil {
                    updated.expirationDate = expiration
                    updated.expirationSource = source
                }
                if updated.lastOutcome == .never {
                    updated.lastOutcome = .skippedValid
                }
                state.setRecord(updated)
            case .renew:
                enqueueRenewal(appID: app.id, force: false)
                queuedCount += 1
            }
        }
        persistState()
        if queuedCount > 0 {
            appendLog(appID: nil, appName: "调度", level: .info, message: "\(reason)：已将 \(queuedCount) 个待续签应用加入串行队列")
        } else {
            if refreshReachability {
                await refreshDevices(probeReachability: true)
            }
            if reason == "手动检查" {
                if enabledApps.isEmpty {
                    appendLog(appID: nil, appName: "调度", level: .info, message: "手动检查：当前没有已启用的托管应用")
                } else {
                    let remaining = HealthEvaluator.formatRemaining(expirationDate: soonestExpirationDate, now: Date())
                    appendLog(appID: nil, appName: "调度", level: .info, message: "手动检查：全部启用应用签名有效（最短剩余 \(remaining)），无需续签")
                }
            }
        }
    }

    func renewNow(appID: UUID, force: Bool = true) {
        enqueueRenewal(appID: appID, force: force)
    }

    private func enqueueRenewal(appID: UUID, force: Bool) {
        if let idx = pendingJobs.firstIndex(where: { $0.appID == appID }) {
            if force {
                pendingJobs[idx] = (appID, true)
            }
            return
        }
        if (phases[appID] ?? .idle) != .idle {
            return
        }
        pendingJobs.append((appID, force))
        queuedAppIDs.insert(appID)
        drainQueueIfNeeded()
    }

    private func drainQueueIfNeeded() {
        guard activeQueueTask == nil else { return }
        activeQueueTask = Task { [weak self] in
            guard let self else { return }
            defer { self.activeQueueTask = nil }

            while !self.pendingJobs.isEmpty {
                let job = self.pendingJobs.removeFirst()
                self.queuedAppIDs.remove(job.appID)
                await self.executeSingleRenewal(appID: job.appID, force: job.force)
            }
            self.syncSchedulerInterval()
        }
    }

    private func executeSingleRenewal(appID: UUID, force: Bool) async {
        guard let app = config.apps.first(where: { $0.id == appID }) else { return }

        if pairedDevices.isEmpty {
            await refreshDevices(probeReachability: false)
        }

        phases[appID] = .checkingDevice
        liveMessages[appID] = "准备检查…"

        let existing = state.record(for: appID)
        let settings = config.settings
        let devicesSnapshot = pairedDevices
        let storeRef = store

        let result = await RenewalEngine.renewApp(
            app: app,
            existingRecord: existing,
            settings: settings,
            store: storeRef,
            pairedDevices: devicesSnapshot,
            force: force,
            onPhaseChange: { [weak self] phase, msg in
                Task { @MainActor [weak self] in
                    self?.phases[appID] = phase
                    self?.liveMessages[appID] = msg
                }
            },
            onLog: { [weak self] level, msg in
                Task { @MainActor [weak self] in
                    self?.appendLog(appID: appID, appName: app.displayName, level: level, message: msg)
                }
            }
        )

        phases[appID] = .idle
        liveMessages[appID] = nil
        state.setRecord(result.record)

        // Update device reachability badge from renewal outcome
        if let udid = result.record.deviceUDID,
           let dev = pairedDevices.first(where: { $0.udid == udid })
        {
            if result.outcome == .succeeded {
                var existingSet = reachabilityByUDID[udid]?.installedBundleIDs ?? []
                existingSet.insert(app.bundleID)
                reachabilityByUDID[udid] = DeviceReachability(
                    device: dev,
                    reachable: true,
                    installedBundleIDs: existingSet,
                    installedDeveloperApps: reachabilityByUDID[udid]?.installedDeveloperApps ?? [],
                    detail: "在线"
                )
            } else if result.outcome == .waitingForDevice {
                reachabilityByUDID[udid] = DeviceReachability(device: dev, reachable: false, installedBundleIDs: [], detail: "暂不可达")
            }
        }

        handleNotification(for: app, result: result)
        persistState()
        now = Date()
    }

    private func handleNotification(for app: ManagedAppConfig, result: RenewalResult) {
        guard config.settings.notificationsEnabled else { return }
        switch result.outcome {
        case .succeeded:
            clearCooldowns(for: app.id)
            DesktopNotifier.send(title: "\(app.displayName) 已自动续签", message: result.message)

        case .waitingForDevice:
            guard let exp = result.record.expirationDate else { return }
            let remainingH = exp.timeIntervalSinceNow / 3600.0
            guard remainingH < RenewalEngine.warnUnreachableHours else { return }
            sendWithCooldown(
                key: "unreachable:\(app.id.uuidString)",
                title: "\(app.displayName) 即将需要续签",
                message: "手机暂未连入同一 Wi-Fi，签名将在 \(max(0, Int(remainingH))) 小时内过期，连入同 Wi-Fi 后会自动续签。"
            )

        case .failed:
            sendWithCooldown(
                key: "failed:\(app.id.uuidString)",
                title: "\(app.displayName) 自动续签失败",
                message: result.record.lastError ?? result.message
            )

        case .never, .skippedValid:
            break
        }
    }

    private func sendWithCooldown(key: String, title: String, message: String, cooldown: TimeInterval = 12 * 3600) {
        let nowDate = Date()
        if let last = state.notificationCooldowns[key], nowDate.timeIntervalSince(last) < cooldown {
            return
        }
        DesktopNotifier.send(title: title, message: message)
        state.notificationCooldowns[key] = nowDate
    }

    private func clearCooldowns(for appID: UUID) {
        let suffix = ":\(appID.uuidString)"
        for key in state.notificationCooldowns.keys where key.hasSuffix(suffix) {
            state.notificationCooldowns.removeValue(forKey: key)
        }
    }

    // MARK: - Config CRUD

    func upsertApp(_ app: ManagedAppConfig) {
        if let idx = config.apps.firstIndex(where: { $0.id == app.id }) {
            config.apps[idx] = app
            appendLog(appID: app.id, appName: app.displayName, level: .info, message: "已更新项目配置")
        } else {
            config.apps.append(app)
            appendLog(appID: app.id, appName: app.displayName, level: .info, message: "已添加托管项目（\(app.bundleID)）")
        }
        persistConfig()
        syncMissingLocalProfiles()
    }

    func removeApp(id: UUID) {
        guard let idx = config.apps.firstIndex(where: { $0.id == id }) else { return }
        let removed = config.apps.remove(at: idx)
        state.records.removeValue(forKey: id.uuidString)
        pendingJobs.removeAll { $0.appID == id }
        queuedAppIDs.remove(id)
        appendLog(appID: nil, appName: removed.displayName, level: .info, message: "已移除托管项目")
        persistConfig()
        persistState()
        syncSchedulerInterval()
    }

    func toggleAppEnabled(id: UUID) {
        guard let idx = config.apps.firstIndex(where: { $0.id == id }) else { return }
        config.apps[idx].enabled.toggle()
        persistConfig()
        syncSchedulerInterval()
    }

    func updateSettings(_ mutate: (inout GlobalSettings) -> Void) {
        let oldInterval = config.settings.checkIntervalMinutes
        let oldRenewBefore = config.settings.renewBeforeHours
        mutate(&config.settings)
        persistConfig()
        if config.settings.checkIntervalMinutes != oldInterval {
            restartScheduler()
        }
        if config.settings.renewBeforeHours != oldRenewBefore {
            Task { [weak self] in
                await self?.checkAllDueApps(reason: "续签策略更新")
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if LaunchAtLoginManager.setEnabled(enabled) {
            launchAtLogin = LaunchAtLoginManager.isEnabled
            appendLog(appID: nil, appName: "系统", level: .info, message: enabled ? "已开启登录自动常驻" : "已关闭登录自动常驻")
        }
    }

    var primaryInstalledDeveloperApps: [InstalledDeveloperApp] {
        primaryReachability?.installedDeveloperApps ?? []
    }

    var lastCheckSummaryText: String {
        guard let last = effectiveLastCheckAt else { return "尚未巡检" }
        return "上次 \(Self.shortClockFormatter.string(from: last))"
    }

    var nextCheckCountdownText: String {
        guard let nextCheckAt else { return "已就绪" }
        let suffix = isFastRetryingForDevice ? "后重试" : "后检查"
        let mins = Int(ceil(nextCheckAt.timeIntervalSince(now) / 60.0))
        if mins <= 0 { return isFastRetryingForDevice ? "即将重试" : "即将检查" }
        if mins >= 60 {
            return "\(mins / 60)小时\(mins % 60 > 0 ? " \(mins % 60)分" : "")\(suffix)"
        }
        return "\(mins) 分钟\(suffix)"
    }

    private static let shortClockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    func refreshInspectorData(probeDevice: Bool = true) async {
        let profiles = await Task.detached(priority: .userInitiated) {
            ProfileInspector.listAllProfiles()
        }.value
        let certs = await Task.detached(priority: .userInitiated) {
            ProfileInspector.listSigningCertificates()
        }.value
        allLocalProfiles = profiles
        signingCertificates = certs
        if probeDevice {
            await refreshDevices(probeReachability: true)
        }
    }

    func launchAppOnDevice(bundleID: String, displayName: String, preferredDeviceUDID: String? = nil) {
        Task {
            guard let device = resolveCachedDevice(preferredUDID: preferredDeviceUDID) else {
                appendLog(appID: nil, appName: displayName, level: .error, message: "未找到可用目标设备，无法远程启动")
                return
            }
            do {
                try await DeviceManager.launchApp(
                    device: device,
                    bundleID: bundleID,
                    developerDir: config.settings.developerDir
                )
                inspectorNotice = "已在 \(device.name) 上启动 \(displayName)"
                appendLog(appID: nil, appName: displayName, level: .success, message: "已在 \(device.name) 上远程启动")
            } catch {
                inspectorNotice = error.localizedDescription
                appendLog(appID: nil, appName: displayName, level: .error, message: error.localizedDescription)
            }
        }
    }

    func uninstallAppFromDevice(bundleID: String, displayName: String) {
        Task {
            guard let device = primaryDevice else { return }
            do {
                try await DeviceManager.uninstallApp(
                    device: device,
                    bundleID: bundleID,
                    developerDir: config.settings.developerDir
                )
                inspectorNotice = "已从 \(device.name) 卸载 \(displayName)"
                appendLog(appID: nil, appName: displayName, level: .info, message: "已从 \(device.name) 远程卸载（\(bundleID)）")
                await refreshDevices(probeReachability: true)
            } catch {
                inspectorNotice = error.localizedDescription
                appendLog(appID: nil, appName: displayName, level: .error, message: error.localizedDescription)
            }
        }
    }

    func pruneExpiredProfiles() {
        Task {
            let count = await Task.detached(priority: .userInitiated) {
                ProfileInspector.pruneExpiredProfiles()
            }.value
            inspectorNotice = count > 0 ? "已清理 \(count) 份已过期描述文件" : "本机没有已过期的描述文件"
            appendLog(appID: nil, appName: "清理", level: .info, message: inspectorNotice ?? "")
            await refreshInspectorData(probeDevice: false)
        }
    }

    private func resolveCachedDevice(preferredUDID: String?) -> PairedDevice? {
        if let udid = preferredUDID ?? config.settings.defaultDeviceUDID,
           let matched = pairedDevices.first(where: { $0.udid == udid })
        {
            return matched
        }
        return primaryDevice
    }

    func clearLogs() {
        state.recentLogs.removeAll()
        persistState()
    }

    // MARK: - Helpers

    func syncMissingLocalProfiles() {
        var changed = false
        for app in config.apps {
            var rec = state.record(for: app.id)
            if rec.expirationDate == nil {
                let profiles = ProfileInspector.findMatchingProfiles(teamID: app.teamID, bundleID: app.bundleID)
                if let newest = profiles.first {
                    rec.profileUUID = newest.uuid
                    rec.creationDate = newest.creationDate
                    rec.expirationDate = newest.expirationDate
                    rec.expirationSource = "本机描述文件"
                    state.setRecord(rec)
                    changed = true
                }
            }
        }
        if changed {
            persistState()
        }
    }

    func appendLog(appID: UUID?, appName: String, level: RenewalLogEntry.Level, message: String) {
        let entry = RenewalLogEntry(appID: appID, appName: appName, level: level, message: message)
        state.appendLog(entry)
        store.appendFileLog(entry)
        persistState()
    }

    func persistConfig() {
        try? store.saveConfig(config)
    }

    func persistState() {
        try? store.saveState(state)
    }
}
