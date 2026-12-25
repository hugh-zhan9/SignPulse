import Foundation

public struct GlobalSettings: Codable, Equatable, Sendable {
    public var renewBeforeHours: Double
    public var checkIntervalMinutes: Int
    public var developerDir: String
    public var notificationsEnabled: Bool
    public var showDaysInMenuBar: Bool
    public var defaultDeviceUDID: String?

    public static let `default` = GlobalSettings(
        renewBeforeHours: 144,
        checkIntervalMinutes: 15,
        developerDir: "/Applications/Xcode.app/Contents/Developer",
        notificationsEnabled: true,
        showDaysInMenuBar: true,
        defaultDeviceUDID: nil
    )

    public init(
        renewBeforeHours: Double = 144,
        checkIntervalMinutes: Int = 15,
        developerDir: String = "/Applications/Xcode.app/Contents/Developer",
        notificationsEnabled: Bool = true,
        showDaysInMenuBar: Bool = true,
        defaultDeviceUDID: String? = nil
    ) {
        self.renewBeforeHours = renewBeforeHours
        self.checkIntervalMinutes = checkIntervalMinutes
        self.developerDir = developerDir
        self.notificationsEnabled = notificationsEnabled
        self.showDaysInMenuBar = showDaysInMenuBar
        self.defaultDeviceUDID = defaultDeviceUDID
    }
}

public struct ManagedAppConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var displayName: String
    public var projectPath: String
    public var scheme: String
    public var bundleID: String
    public var teamID: String
    public var configuration: String
    public var deviceUDID: String?
    public var sourcePackagesDir: String?
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        displayName: String,
        projectPath: String,
        scheme: String,
        bundleID: String,
        teamID: String,
        configuration: String = "Debug",
        deviceUDID: String? = nil,
        sourcePackagesDir: String? = nil,
        enabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.projectPath = projectPath
        self.scheme = scheme
        self.bundleID = bundleID
        self.teamID = teamID
        self.configuration = configuration
        self.deviceUDID = deviceUDID
        self.sourcePackagesDir = sourcePackagesDir
        self.enabled = enabled
    }
}

public struct SignPulseConfig: Codable, Equatable, Sendable {
    public var settings: GlobalSettings
    public var apps: [ManagedAppConfig]

    public init(settings: GlobalSettings = .default, apps: [ManagedAppConfig] = []) {
        self.settings = settings
        self.apps = apps
    }
}

public enum RenewalPhase: String, Codable, Equatable, Sendable {
    case idle
    case checkingDevice
    case building
    case installing
}

public enum LastOutcome: String, Codable, Equatable, Sendable {
    case never
    case succeeded
    case skippedValid
    case waitingForDevice
    case failed
}

public struct AppRuntimeRecord: Codable, Equatable, Sendable {
    public var appID: UUID
    public var deviceUDID: String?
    public var deviceName: String?
    public var profileUUID: String?
    public var creationDate: Date?
    public var expirationDate: Date?
    public var lastInstalledAt: Date?
    public var lastCheckedAt: Date?
    public var lastOutcome: LastOutcome
    public var lastMessage: String?
    public var lastError: String?
    public var expirationSource: String?

    public init(
        appID: UUID,
        deviceUDID: String? = nil,
        deviceName: String? = nil,
        profileUUID: String? = nil,
        creationDate: Date? = nil,
        expirationDate: Date? = nil,
        lastInstalledAt: Date? = nil,
        lastCheckedAt: Date? = nil,
        lastOutcome: LastOutcome = .never,
        lastMessage: String? = nil,
        lastError: String? = nil,
        expirationSource: String? = nil
    ) {
        self.appID = appID
        self.deviceUDID = deviceUDID
        self.deviceName = deviceName
        self.profileUUID = profileUUID
        self.creationDate = creationDate
        self.expirationDate = expirationDate
        self.lastInstalledAt = lastInstalledAt
        self.lastCheckedAt = lastCheckedAt
        self.lastOutcome = lastOutcome
        self.lastMessage = lastMessage
        self.lastError = lastError
        self.expirationSource = expirationSource
    }
}

public struct RenewalLogEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Level: String, Codable, Equatable, Sendable {
        case info
        case success
        case warning
        case error
    }

    public var id: UUID
    public var timestamp: Date
    public var appID: UUID?
    public var appName: String
    public var level: Level
    public var message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        appID: UUID? = nil,
        appName: String,
        level: Level,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.appID = appID
        self.appName = appName
        self.level = level
        self.message = message
    }
}

public struct SignPulseState: Codable, Equatable, Sendable {
    public var records: [String: AppRuntimeRecord]
    public var notificationCooldowns: [String: Date]
    public var recentLogs: [RenewalLogEntry]

    public init(
        records: [String: AppRuntimeRecord] = [:],
        notificationCooldowns: [String: Date] = [:],
        recentLogs: [RenewalLogEntry] = []
    ) {
        self.records = records
        self.notificationCooldowns = notificationCooldowns
        self.recentLogs = recentLogs
    }

    public func record(for appID: UUID) -> AppRuntimeRecord {
        records[appID.uuidString] ?? AppRuntimeRecord(appID: appID)
    }

    public mutating func setRecord(_ record: AppRuntimeRecord) {
        records[record.appID.uuidString] = record
    }

    public mutating func appendLog(_ entry: RenewalLogEntry, maxCount: Int = 300) {
        recentLogs.append(entry)
        if recentLogs.count > maxCount {
            recentLogs.removeFirst(recentLogs.count - maxCount)
        }
    }
}

public struct ProfileMetadata: Equatable, Sendable {
    public let path: URL
    public let uuid: String
    public let name: String
    public let applicationIdentifier: String
    public let teamIdentifiers: [String]
    public let provisionedDevices: [String]
    public let creationDate: Date
    public let expirationDate: Date

    public init(
        path: URL,
        uuid: String,
        name: String,
        applicationIdentifier: String,
        teamIdentifiers: [String],
        provisionedDevices: [String],
        creationDate: Date,
        expirationDate: Date
    ) {
        self.path = path
        self.uuid = uuid
        self.name = name
        self.applicationIdentifier = applicationIdentifier
        self.teamIdentifiers = teamIdentifiers
        self.provisionedDevices = provisionedDevices
        self.creationDate = creationDate
        self.expirationDate = expirationDate
    }

    public func covers(deviceUDID: String) -> Bool {
        provisionedDevices.isEmpty || provisionedDevices.contains(deviceUDID)
    }
}

public struct PairedDevice: Equatable, Identifiable, Sendable {
    public var id: String { udid }
    public let udid: String
    public let coreDeviceIdentifier: String
    public let name: String
    public let model: String
    public let platform: String
    public let reality: String
    public let pairingState: String
    public let tunnelState: String

    public init(
        udid: String,
        coreDeviceIdentifier: String,
        name: String,
        model: String,
        platform: String,
        reality: String,
        pairingState: String,
        tunnelState: String
    ) {
        self.udid = udid
        self.coreDeviceIdentifier = coreDeviceIdentifier
        self.name = name
        self.model = model
        self.platform = platform
        self.reality = reality
        self.pairingState = pairingState
        self.tunnelState = tunnelState
    }

    public var isPhysicalPairedIOS: Bool {
        platform.caseInsensitiveCompare("iOS") == .orderedSame
            && reality.caseInsensitiveCompare("physical") == .orderedSame
            && pairingState.caseInsensitiveCompare("paired") == .orderedSame
    }
}

public struct DeviceReachability: Equatable, Sendable {
    public let device: PairedDevice
    public let reachable: Bool
    public let installedBundleIDs: Set<String>
    public let installedDeveloperApps: [InstalledDeveloperApp]
    public let detail: String
    public let checkedAt: Date

    public init(
        device: PairedDevice,
        reachable: Bool,
        installedBundleIDs: Set<String>,
        installedDeveloperApps: [InstalledDeveloperApp] = [],
        detail: String,
        checkedAt: Date = Date()
    ) {
        self.device = device
        self.reachable = reachable
        self.installedBundleIDs = installedBundleIDs
        self.installedDeveloperApps = installedDeveloperApps
        self.detail = detail
        self.checkedAt = checkedAt
    }
}

public struct InstalledDeveloperApp: Equatable, Identifiable, Sendable {
    public var id: String { bundleIdentifier }
    public let name: String
    public let bundleIdentifier: String
    public let version: String
    public let bundleVersion: String

    public init(name: String, bundleIdentifier: String, version: String, bundleVersion: String) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.bundleVersion = bundleVersion
    }
}

public struct SigningCertificateInfo: Equatable, Identifiable, Sendable {
    public var id: String { sha1 }
    public let sha1: String
    public let commonName: String
    public let expirationDate: Date?

    public init(sha1: String, commonName: String, expirationDate: Date?) {
        self.sha1 = sha1
        self.commonName = commonName
        self.expirationDate = expirationDate
    }
}

public enum SignatureHealth: Int, Comparable, Sendable {
    case healthy = 0
    case renewing = 1
    case dueSoon = 2
    case critical = 3

    public static func < (lhs: SignatureHealth, rhs: SignatureHealth) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum HealthEvaluator {
    public static let fullValiditySeconds: TimeInterval = 7 * 24 * 3600

    public static func evaluate(
        enabled: Bool,
        phase: RenewalPhase,
        record: AppRuntimeRecord,
        renewBeforeHours: Double,
        now: Date = Date()
    ) -> SignatureHealth {
        guard enabled else { return .healthy }
        if phase != .idle {
            return .renewing
        }
        if record.lastOutcome == .failed {
            return .critical
        }
        guard let exp = record.expirationDate else {
            return .dueSoon
        }
        let remainingHours = exp.timeIntervalSince(now) / 3600.0
        if remainingHours <= 24 {
            return .critical
        }
        if remainingHours < renewBeforeHours {
            return .dueSoon
        }
        return .healthy
    }

    public static func progressFraction(expirationDate: Date?, now: Date = Date()) -> Double {
        guard let exp = expirationDate else { return 0 }
        let remaining = exp.timeIntervalSince(now)
        if remaining <= 0 { return 0 }
        return min(1.0, max(0.0, remaining / fullValiditySeconds))
    }

    public static func formatRemaining(expirationDate: Date?, now: Date = Date()) -> String {
        guard let exp = expirationDate else { return "未知" }
        let seconds = exp.timeIntervalSince(now)
        if seconds <= 0 {
            let agoHours = Int(abs(seconds) / 3600)
            if agoHours >= 24 {
                return "已过期 \(agoHours / 24)天"
            }
            return agoHours > 0 ? "已过期 \(agoHours)小时" : "已过期"
        }
        let totalMinutes = Int(seconds / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days)天 \(hours)小时"
        }
        if hours > 0 {
            return "\(hours)小时 \(minutes)分"
        }
        return "\(max(1, minutes))分钟"
    }

    public static func shortMenuBarBadge(expirationDate: Date?, now: Date = Date()) -> String {
        guard let exp = expirationDate else { return "?" }
        let seconds = exp.timeIntervalSince(now)
        if seconds <= 0 { return "0h" }
        let hours = Int(seconds / 3600)
        if hours >= 24 {
            return "\(hours / 24)d"
        }
        return "\(max(1, hours))h"
    }
}
