import Foundation

public struct DetectedProjectMetadata: Equatable, Sendable {
    public var displayName: String
    public var projectPath: String
    public var scheme: String
    public var bundleID: String
    public var teamID: String
    public var sourcePackagesDir: String?

    public init(
        displayName: String,
        projectPath: String,
        scheme: String,
        bundleID: String,
        teamID: String,
        sourcePackagesDir: String? = nil
    ) {
        self.displayName = displayName
        self.projectPath = projectPath
        self.scheme = scheme
        self.bundleID = bundleID
        self.teamID = teamID
        self.sourcePackagesDir = sourcePackagesDir
    }
}

public enum XcodeProjectParser {
    public static func inspect(projectURL: URL, fallbackTeamID: String? = nil) -> DetectedProjectMetadata {
        let standardized = projectURL.standardizedFileURL
        let baseName = standardized.deletingPathExtension().lastPathComponent
        let parentDir = standardized.deletingLastPathComponent()

        let pbxprojURL = standardized.appendingPathComponent("project.pbxproj")
        let pbxText = (try? String(contentsOf: pbxprojURL, encoding: .utf8)) ?? ""

        let scheme = detectScheme(projectURL: standardized, fallback: baseName)
        let bundleID = firstUniqueMatch(
            pattern: #"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([A-Za-z0-9._-]+)"?\s*;"#,
            in: pbxText
        ) ?? ""
        let teamID = firstUniqueMatch(
            pattern: #"DEVELOPMENT_TEAM\s*=\s*"?([A-Z0-9]{10})"?\s*;"#,
            in: pbxText
        ) ?? fallbackTeamID ?? ProfileInspector.detectDefaultTeamID() ?? ""

        let displayName = detectDisplayName(projectParentDir: parentDir, pbxText: pbxText) ?? scheme
        let sourcePackagesDir = detectExistingSourcePackagesDir(projectParentDir: parentDir)

        return DetectedProjectMetadata(
            displayName: displayName,
            projectPath: standardized.path,
            scheme: scheme,
            bundleID: bundleID,
            teamID: teamID,
            sourcePackagesDir: sourcePackagesDir
        )
    }

    private static func detectScheme(projectURL: URL, fallback: String) -> String {
        let schemesDir = projectURL.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(at: schemesDir, includingPropertiesForKeys: nil) {
            let names = items
                .filter { $0.pathExtension == "xcscheme" }
                .map { $0.deletingPathExtension().lastPathComponent }
                .sorted()
            if names.contains(fallback) {
                return fallback
            }
            if let first = names.first {
                return first
            }
        }
        return fallback
    }

    private static func detectDisplayName(projectParentDir: URL, pbxText: String) -> String? {
        guard let relInfoPlist = firstUniqueMatch(
            pattern: #"INFOPLIST_FILE\s*=\s*"?([^";\n]+)"?\s*;"#,
            in: pbxText
        ) else {
            return nil
        }
        let plistURL = projectParentDir.appendingPathComponent(relInfoPlist)
        guard let data = try? Data(contentsOf: plistURL),
              let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = raw as? [String: Any]
        else {
            return nil
        }
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = dict[key] as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !value.contains("$(")
            {
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func detectExistingSourcePackagesDir(projectParentDir: URL) -> String? {
        let candidates = [
            projectParentDir.appendingPathComponent("build/SourcePackages", isDirectory: true),
            projectParentDir.appendingPathComponent("SourcePackages", isDirectory: true),
        ]
        var isDir: ObjCBool = false
        for candidate in candidates {
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate.path
            }
        }
        return nil
    }

    static func firstUniqueMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: range)
        var seen: [String] = []
        for match in matches {
            guard match.numberOfRanges > 1,
                  let subRange = Range(match.range(at: 1), in: text)
            else { continue }
            let val = String(text[subRange])
            if !val.contains("$("), !seen.contains(val) {
                seen.append(val)
            }
        }
        return seen.first
    }
}
