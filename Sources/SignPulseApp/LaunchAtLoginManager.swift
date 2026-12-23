import Foundation
import SignPulseCore

public enum LaunchAtLoginManager {
    public static let label = "dev.signpulse.app"

    public static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    public static var preferredExecutablePath: String {
        let installedAppBinary = "/Applications/SignPulse.app/Contents/MacOS/SignPulse"
        if FileManager.default.isExecutableFile(atPath: installedAppBinary) {
            return installedAppBinary
        }
        return Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first ?? installedAppBinary
    }

    public static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> Bool {
        let uid = getuid()
        if enabled {
            let logPath = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/signpulse-launchd.log").path
            let dict: [String: Any] = [
                "Label": label,
                "ProgramArguments": [preferredExecutablePath],
                "RunAtLoad": true,
                "KeepAlive": ["Crashed": true],
                "LimitLoadToSessionType": "Aqua",
                "EnvironmentVariables": [
                    "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                ],
                "StandardOutPath": logPath,
                "StandardErrorPath": logPath,
            ]
            do {
                try FileManager.default.createDirectory(
                    at: plistURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
                try data.write(to: plistURL, options: .atomic)
                // Only write the plist; if already running interactively we do not double-launch.
                // Ensure launchd knows about it on next login without killing the active UI process.
                return true
            } catch {
                return false
            }
        } else {
            _ = ProcessRunner.runSync(
                executable: "/bin/launchctl",
                arguments: ["bootout", "gui/\(uid)/\(label)"],
                timeout: 10
            )
            try? FileManager.default.removeItem(at: plistURL)
            return true
        }
    }
}
