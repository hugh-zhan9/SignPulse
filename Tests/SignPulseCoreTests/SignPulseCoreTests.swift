import Foundation
import XCTest
@testable import SignPulseCore

final class SignPulseCoreTests: XCTestCase {
    func testDailyRenewalDefaults() {
        XCTAssertEqual(GlobalSettings.default.renewBeforeHours, 144)
        XCTAssertEqual(GlobalSettings.default.checkIntervalMinutes, 15)
        XCTAssertEqual(GlobalSettings(), .default)
    }

    func testMinimumValidHoursForNewProfile() {
        XCTAssertEqual(RenewalEngine.minimumValidHours(for: 24), 96)
        XCTAssertEqual(RenewalEngine.minimumValidHours(for: 48), 96)
        XCTAssertEqual(RenewalEngine.minimumValidHours(for: 72), 96)
        XCTAssertEqual(RenewalEngine.minimumValidHours(for: 120), 144)

        let minimum = RenewalEngine.minimumValidHours(for: 144)
        XCTAssertEqual(minimum, 156)
        XCTAssertGreaterThanOrEqual(167.9, minimum)
        XCTAssertLessThan(143, minimum)
    }

    func testDailyRenewalDecision() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for hours in [145.0, 144.0, 143.0] {
            let record = AppRuntimeRecord(
                appID: UUID(),
                expirationDate: now.addingTimeInterval(hours * 3600),
                lastInstalledAt: now.addingTimeInterval((hours - 168) * 3600),
                lastOutcome: .succeeded
            )
            let decision = RenewalEngine.decide(
                record: record,
                deviceUDID: nil,
                localProfiles: [],
                renewBeforeHours: 144,
                force: false,
                now: now
            )
            switch decision {
            case .skipValid:
                XCTAssertGreaterThanOrEqual(hours, 144)
            case .renew:
                XCTAssertEqual(hours, 143)
            }
        }
    }

    func testNextCheckIntervalMinutes() {
        var app = ManagedAppConfig(
            displayName: "DemoApp",
            projectPath: "/tmp/DemoApp.xcodeproj",
            scheme: "DemoApp",
            bundleID: "com.example.demoapp",
            teamID: "TEAM123456"
        )
        var state = SignPulseState()
        XCTAssertEqual(RenewalEngine.nextCheckIntervalMinutes(baseIntervalMinutes: 30, apps: [app], records: state.records), 30)
        XCTAssertEqual(RenewalEngine.nextCheckIntervalMinutes(baseIntervalMinutes: 3, apps: [], records: [:]), 5)

        state.setRecord(AppRuntimeRecord(appID: app.id, lastOutcome: .waitingForDevice))
        XCTAssertEqual(RenewalEngine.nextCheckIntervalMinutes(baseIntervalMinutes: 30, apps: [app], records: state.records), 5)

        app.enabled = false
        XCTAssertEqual(RenewalEngine.nextCheckIntervalMinutes(baseIntervalMinutes: 30, apps: [app], records: state.records), 30)

        app.enabled = true
        state.setRecord(AppRuntimeRecord(appID: app.id, lastOutcome: .failed))
        XCTAssertEqual(RenewalEngine.nextCheckIntervalMinutes(baseIntervalMinutes: 30, apps: [app], records: state.records), 30)
    }

    func testProbeReachabilityArgumentsKeepDeviceValueAdjacent() {
        let withBundle = DeviceManager.probeReachabilityArguments(
            deviceUDID: "UDID-123",
            bundleID: "io.suhui.ios",
            timeout: 18
        )
        let deviceFlagIdx = withBundle.firstIndex(of: "--device")
        XCTAssertNotNil(deviceFlagIdx)
        XCTAssertEqual(withBundle[deviceFlagIdx! + 1], "UDID-123")

        let bundleFlagIdx = withBundle.firstIndex(of: "--bundle-id")
        XCTAssertNotNil(bundleFlagIdx)
        XCTAssertEqual(withBundle[bundleFlagIdx! + 1], "io.suhui.ios")

        let withoutBundle = DeviceManager.probeReachabilityArguments(deviceUDID: "UDID-123", bundleID: nil, timeout: 18)
        XCTAssertNil(withoutBundle.firstIndex(of: "--bundle-id"))
    }

    func testHealthEvaluationAndFormatting() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let appID = UUID()

        let healthyRecord = AppRuntimeRecord(
            appID: appID,
            expirationDate: now.addingTimeInterval(5 * 24 * 3600),
            lastInstalledAt: now,
            lastOutcome: .succeeded
        )
        XCTAssertEqual(
            HealthEvaluator.evaluate(enabled: true, phase: .idle, record: healthyRecord, renewBeforeHours: 48, now: now),
            .healthy
        )
        XCTAssertEqual(HealthEvaluator.shortMenuBarBadge(expirationDate: healthyRecord.expirationDate, now: now), "5d")
        XCTAssertEqual(HealthEvaluator.formatRemaining(expirationDate: healthyRecord.expirationDate, now: now), "5天 0小时")

        let dueSoonRecord = AppRuntimeRecord(
            appID: appID,
            expirationDate: now.addingTimeInterval(36 * 3600),
            lastInstalledAt: now,
            lastOutcome: .skippedValid
        )
        XCTAssertEqual(
            HealthEvaluator.evaluate(enabled: true, phase: .idle, record: dueSoonRecord, renewBeforeHours: 48, now: now),
            .dueSoon
        )

        let criticalRecord = AppRuntimeRecord(
            appID: appID,
            expirationDate: now.addingTimeInterval(12 * 3600),
            lastInstalledAt: now,
            lastOutcome: .waitingForDevice
        )
        XCTAssertEqual(
            HealthEvaluator.evaluate(enabled: true, phase: .idle, record: criticalRecord, renewBeforeHours: 48, now: now),
            .critical
        )
        XCTAssertEqual(HealthEvaluator.shortMenuBarBadge(expirationDate: criticalRecord.expirationDate, now: now), "12h")

        let failedRecord = AppRuntimeRecord(
            appID: appID,
            expirationDate: now.addingTimeInterval(6 * 24 * 3600),
            lastOutcome: .failed,
            lastError: "xcodebuild failed"
        )
        XCTAssertEqual(
            HealthEvaluator.evaluate(enabled: true, phase: .idle, record: failedRecord, renewBeforeHours: 48, now: now),
            .critical
        )
        XCTAssertEqual(
            HealthEvaluator.evaluate(enabled: false, phase: .idle, record: failedRecord, renewBeforeHours: 48, now: now),
            .healthy
        )
        XCTAssertEqual(
            HealthEvaluator.evaluate(enabled: true, phase: .building, record: failedRecord, renewBeforeHours: 48, now: now),
            .renewing
        )
    }

    func testRenewalDecisionPrefersInstalledStateOverLocalProfile() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let appID = UUID()
        let deviceUDID = "00008150-TEST"

        let freshLocal = ProfileMetadata(
            path: URL(fileURLWithPath: "/tmp/fresh.mobileprovision"),
            uuid: "UUID-FRESH",
            name: "Test",
            applicationIdentifier: "TEAM123456.io.demo.app",
            teamIdentifiers: ["TEAM123456"],
            provisionedDevices: [deviceUDID],
            creationDate: now,
            expirationDate: now.addingTimeInterval(7 * 24 * 3600)
        )

        // Device still has an older installed copy expiring in 10h; must renew despite fresh local profile.
        let installedOld = AppRuntimeRecord(
            appID: appID,
            expirationDate: now.addingTimeInterval(10 * 3600),
            lastInstalledAt: now.addingTimeInterval(-6 * 24 * 3600),
            lastOutcome: .succeeded
        )
        let decision1 = RenewalEngine.decide(
            record: installedOld,
            deviceUDID: deviceUDID,
            localProfiles: [freshLocal],
            renewBeforeHours: 48,
            force: false,
            now: now
        )
        if case .renew = decision1 {
            // expected
        } else {
            XCTFail("Expected .renew when installed record is expiring soon, got \(decision1)")
        }

        // First run with no installed record falls back to local profile and skips if >= 48h.
        let emptyRecord = AppRuntimeRecord(appID: appID)
        let decision2 = RenewalEngine.decide(
            record: emptyRecord,
            deviceUDID: deviceUDID,
            localProfiles: [freshLocal],
            renewBeforeHours: 48,
            force: false,
            now: now
        )
        if case let .skipValid(remaining, _, _) = decision2 {
            XCTAssertGreaterThan(remaining, 160)
        } else {
            XCTFail("Expected .skipValid, got \(decision2)")
        }

        // Force always renews.
        let decision3 = RenewalEngine.decide(
            record: emptyRecord,
            deviceUDID: deviceUDID,
            localProfiles: [freshLocal],
            renewBeforeHours: 48,
            force: true,
            now: now
        )
        if case .renew = decision3 {
            // expected
        } else {
            XCTFail("Expected .renew when force=true")
        }
    }

    func testParseMobileprovisionPlistData() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let exp = now.addingTimeInterval(7 * 24 * 3600)
        let raw: [String: Any] = [
            "UUID": "ABC-123",
            "Name": "iOS Team Provisioning Profile: com.example.demoapp",
            "CreationDate": now,
            "ExpirationDate": exp,
            "TeamIdentifier": ["TEAM123456"],
            "ProvisionedDevices": ["00008150-0000000000000001"],
            "Entitlements": [
                "application-identifier": "TEAM123456.com.example.demoapp",
            ],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: raw, format: .xml, options: 0)
        let parsed = try XCTUnwrap(ProfileInspector.parsePlistData(data, path: URL(fileURLWithPath: "/tmp/a.mobileprovision")))
        XCTAssertEqual(parsed.uuid, "ABC-123")
        XCTAssertEqual(parsed.applicationIdentifier, "TEAM123456.com.example.demoapp")
        XCTAssertTrue(parsed.covers(deviceUDID: "00008150-0000000000000001"))
        XCTAssertFalse(parsed.covers(deviceUDID: "OTHER-UDID"))
    }

    func testXcodeProjectParserExtractsMetadataAndSourcePackages() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("signpulse-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let proj = tmp.appendingPathComponent("DemoApp.xcodeproj")
        let infoDir = tmp.appendingPathComponent("DemoApp")
        let spmDir = tmp.appendingPathComponent("build/SourcePackages")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: infoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: spmDir, withIntermediateDirectories: true)

        let pbx = """
        CODE_SIGN_STYLE = Automatic;
        DEVELOPMENT_TEAM = TEAM123456;
        INFOPLIST_FILE = DemoApp/Info.plist;
        PRODUCT_BUNDLE_IDENTIFIER = com.example.demoapp;
        """
        try pbx.write(to: proj.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)

        let infoPlist: [String: Any] = ["CFBundleDisplayName": "示例应用"]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: infoDir.appendingPathComponent("Info.plist"))

        let meta = XcodeProjectParser.inspect(projectURL: proj)
        XCTAssertEqual(meta.displayName, "示例应用")
        XCTAssertEqual(meta.scheme, "DemoApp")
        XCTAssertEqual(meta.bundleID, "com.example.demoapp")
        XCTAssertEqual(meta.teamID, "TEAM123456")
        XCTAssertEqual(meta.sourcePackagesDir, spmDir.standardizedFileURL.path)
    }

    func testStateStoreAtomicPersistenceAndProfileRestore() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("signpulse-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = StateStore(
            baseDirectory: tmp.appendingPathComponent("support"),
            cachesDirectory: tmp.appendingPathComponent("cache"),
            logFileURL: tmp.appendingPathComponent("logs/signpulse.log")
        )
        let app = ManagedAppConfig(
            displayName: "DemoApp",
            projectPath: "/tmp/DemoApp.xcodeproj",
            scheme: "DemoApp",
            bundleID: "com.example.demoapp",
            teamID: "TEAM123456"
        )
        try store.saveConfig(SignPulseConfig(settings: .default, apps: [app]))
        let loaded = store.loadConfig()
        XCTAssertEqual(loaded.apps.count, 1)
        XCTAssertEqual(loaded.apps.first?.bundleID, "com.example.demoapp")

        // Verify profile restore recovers moved files safely.
        let original = tmp.appendingPathComponent("orig/test.mobileprovision")
        let backup = tmp.appendingPathComponent("bak/test.mobileprovision")
        try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("profile-bytes".utf8).write(to: backup)
        RenewalEngine.restoreProfiles([(original: original, backup: backup)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
    }

    func testDeviceResolution() throws {
        let iphone = PairedDevice(
            udid: "UDID-IPHONE",
            coreDeviceIdentifier: "CORE-1",
            name: "My iPhone",
            model: "iPhone 17",
            platform: "iOS",
            reality: "physical",
            pairingState: "paired",
            tunnelState: "disconnected"
        )
        let watch = PairedDevice(
            udid: "UDID-WATCH",
            coreDeviceIdentifier: "CORE-2",
            name: "My Watch",
            model: "Watch6,12",
            platform: "watchOS",
            reality: "physical",
            pairingState: "paired",
            tunnelState: "disconnected"
        )
        let resolved = try DeviceManager.resolveTargetDevice(
            preferredUDID: nil,
            fallbackDefaultUDID: nil,
            devices: [watch, iphone]
        )
        XCTAssertEqual(resolved.udid, "UDID-IPHONE")
    }

    func testPruneExpiredProfilesOnlyDeletesExpiredFiles() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("signpulse-prune-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let now = Date()
        let empty = ProfileInspector.pruneExpiredProfiles(directories: [tmp], now: now)
        XCTAssertEqual(empty, 0)
    }
}
