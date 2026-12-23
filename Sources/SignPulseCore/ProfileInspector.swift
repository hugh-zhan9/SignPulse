import Foundation

public enum ProfileInspector {
    public static func defaultProfileDirectories(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            homeDirectory.appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles", isDirectory: true),
            homeDirectory.appendingPathComponent("Library/MobileDevice/Provisioning Profiles", isDirectory: true),
        ]
    }

    public static func parseProfile(at url: URL) -> ProfileMetadata? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let (code, data) = ProcessRunner.runDataSync(
            executable: "/usr/bin/security",
            arguments: ["cms", "-D", "-i", url.path],
            timeout: 15
        )
        guard code == 0, !data.isEmpty else { return nil }
        return parsePlistData(data, path: url)
    }

    public static func parsePlistData(_ data: Data, path: URL) -> ProfileMetadata? {
        guard let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = raw as? [String: Any]
        else {
            return nil
        }

        let entitlements = dict["Entitlements"] as? [String: Any] ?? [:]
        guard let appID = entitlements["application-identifier"] as? String,
              !appID.isEmpty,
              let creationDate = dict["CreationDate"] as? Date,
              let expirationDate = dict["ExpirationDate"] as? Date
        else {
            return nil
        }

        let uuid = dict["UUID"] as? String ?? ""
        let name = dict["Name"] as? String ?? path.lastPathComponent
        let teamIDs = dict["TeamIdentifier"] as? [String] ?? []
        let devices = dict["ProvisionedDevices"] as? [String] ?? []

        return ProfileMetadata(
            path: path,
            uuid: uuid,
            name: name,
            applicationIdentifier: appID,
            teamIdentifiers: teamIDs,
            provisionedDevices: devices,
            creationDate: creationDate,
            expirationDate: expirationDate
        )
    }

    public static func findMatchingProfiles(
        teamID: String,
        bundleID: String,
        directories: [URL]? = nil
    ) -> [ProfileMetadata] {
        let expectedAppID = "\(teamID).\(bundleID)"
        let dirs = directories ?? defaultProfileDirectories()
        var results: [ProfileMetadata] = []
        let fm = FileManager.default

        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                continue
            }
            for item in items where item.pathExtension == "mobileprovision" {
                if let profile = parseProfile(at: item), profile.applicationIdentifier == expectedAppID {
                    results.append(profile)
                }
            }
        }

        results.sort { $0.expirationDate > $1.expirationDate }
        return results
    }

    public static func listAllProfiles(directories: [URL]? = nil) -> [ProfileMetadata] {
        let dirs = directories ?? defaultProfileDirectories()
        var results: [ProfileMetadata] = []
        let fm = FileManager.default
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                continue
            }
            for item in items where item.pathExtension == "mobileprovision" {
                if let profile = parseProfile(at: item) {
                    results.append(profile)
                }
            }
        }
        results.sort { $0.expirationDate > $1.expirationDate }
        return results
    }

    public static func pruneExpiredProfiles(directories: [URL]? = nil, now: Date = Date()) -> Int {
        let expired = listAllProfiles(directories: directories).filter { $0.expirationDate <= now }
        var removed = 0
        for profile in expired {
            if (try? FileManager.default.removeItem(at: profile.path)) != nil {
                removed += 1
            }
        }
        return removed
    }

    public static func listSigningCertificates() -> [SigningCertificateInfo] {
        let output = ProcessRunner.runSync(
            executable: "/usr/bin/security",
            arguments: ["find-identity", "-v", "-p", "codesigning"],
            timeout: 10
        )
        guard output.exitCode == 0 else { return [] }
        guard let regex = try? NSRegularExpression(pattern: #"\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)""#) else {
            return []
        }

        var certs: [SigningCertificateInfo] = []
        for line in output.stdout.split(separator: "\n") {
            let text = String(line)
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            guard let match = regex.firstMatch(in: text, range: range),
                  let shaRange = Range(match.range(at: 1), in: text),
                  let nameRange = Range(match.range(at: 2), in: text)
            else { continue }
            let sha1 = String(text[shaRange])
            let name = String(text[nameRange])
            let exp = readCertificateExpiration(commonName: name)
            certs.append(SigningCertificateInfo(sha1: sha1, commonName: name, expirationDate: exp))
        }
        return certs
    }

    private static func readCertificateExpiration(commonName: String) -> Date? {
        let pem = ProcessRunner.runDataSync(
            executable: "/usr/bin/security",
            arguments: ["find-certificate", "-c", commonName, "-p"],
            timeout: 8
        )
        guard pem.exitCode == 0, !pem.data.isEmpty else { return nil }
        let x509 = ProcessRunner.runSync(
            executable: "/usr/bin/openssl",
            arguments: ["x509", "-noout", "-enddate"],
            stdinData: pem.data,
            timeout: 8
        )
        guard x509.exitCode == 0 else { return nil }
        guard let line = x509.stdout.split(separator: "\n").first(where: { $0.hasPrefix("notAfter=") }) else {
            return nil
        }
        let rawDate = String(line.dropFirst("notAfter=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for pattern in ["MMM d HH:mm:ss yyyy zzz", "MMM  d HH:mm:ss yyyy zzz"] {
            formatter.dateFormat = pattern
            if let date = formatter.date(from: rawDate) {
                return date
            }
        }
        return nil
    }

    public static func detectDefaultTeamID(directories: [URL]? = nil) -> String? {
        let dirs = directories ?? defaultProfileDirectories()
        let fm = FileManager.default
        var teams: [String: Date] = [:]
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                continue
            }
            for item in items where item.pathExtension == "mobileprovision" {
                if let profile = parseProfile(at: item), let team = profile.teamIdentifiers.first {
                    if let existing = teams[team] {
                        if profile.creationDate > existing { teams[team] = profile.creationDate }
                    } else {
                        teams[team] = profile.creationDate
                    }
                }
            }
        }
        return teams.max(by: { $0.value < $1.value })?.key
    }
}
