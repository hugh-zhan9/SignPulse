import Foundation

public final class StateStore: Sendable {
    public let baseDirectory: URL
    public let configURL: URL
    public let stateURL: URL
    public let logFileURL: URL
    public let cachesDirectory: URL

    public init(
        baseDirectory: URL? = nil,
        cachesDirectory: URL? = nil,
        logFileURL: URL? = nil
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let base = baseDirectory ?? home.appendingPathComponent("Library/Application Support/SignPulse", isDirectory: true)
        self.baseDirectory = base
        self.configURL = base.appendingPathComponent("config.json")
        self.stateURL = base.appendingPathComponent("state.json")
        self.cachesDirectory = cachesDirectory ?? home.appendingPathComponent("Library/Caches/dev.signpulse.app", isDirectory: true)
        self.logFileURL = logFileURL ?? home.appendingPathComponent("Library/Logs/signpulse.log")
    }

    public func derivedDataURL(for app: ManagedAppConfig) -> URL {
        let safeBundle = app.bundleID.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return cachesDirectory.appendingPathComponent("DerivedData/\(safeBundle)", isDirectory: true)
    }

    public func sourcePackagesURL(for app: ManagedAppConfig) -> URL {
        if let custom = app.sourcePackagesDir?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let safeBundle = app.bundleID.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return baseDirectory.appendingPathComponent("SourcePackages/\(safeBundle)", isDirectory: true)
    }

    public func loadConfig() -> SignPulseConfig {
        guard let data = try? Data(contentsOf: configURL) else {
            return SignPulseConfig()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SignPulseConfig.self, from: data)) ?? SignPulseConfig()
    }

    public func saveConfig(_ config: SignPulseConfig) throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)
        try atomicWrite(data, to: configURL)
    }

    public func loadState() -> SignPulseState {
        guard let data = try? Data(contentsOf: stateURL) else {
            return SignPulseState()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SignPulseState.self, from: data)) ?? SignPulseState()
    }

    public func saveState(_ state: SignPulseState) throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try atomicWrite(data, to: stateURL)
    }

    public func appendFileLog(_ entry: RenewalLogEntry) {
        let dir = logFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        rotateLogIfNeeded(maxBytes: 2 * 1024 * 1024)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "[\(formatter.string(from: entry.timestamp))] [\(entry.level.rawValue.uppercased())] [\(entry.appName)] \(entry.message)\n"
        guard let data = line.data(using: .utf8) else { return }

        if FileManager.default.fileExists(atPath: logFileURL.path),
           let handle = try? FileHandle(forWritingTo: logFileURL)
        {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logFileURL, options: .atomic)
        }
    }

    private func rotateLogIfNeeded(maxBytes: UInt64) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
              let size = attrs[.size] as? UInt64,
              size > maxBytes
        else { return }
        let archived = logFileURL.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: archived)
        try? FileManager.default.moveItem(at: logFileURL, to: archived)
    }

    private func atomicWrite(_ data: Data, to destination: URL) throws {
        let tmp = destination.appendingPathExtension("tmp")
        try data.write(to: tmp, options: .atomic)
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: tmp)
    }
}
