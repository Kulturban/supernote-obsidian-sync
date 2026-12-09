import Foundation

struct SemanticVersion: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: String?

    var description: String {
        let base = "\(major).\(minor).\(patch)"
        if let prerelease, !prerelease.isEmpty {
            return "\(base)-\(prerelease)"
        }
        return base
    }

    init?(rawValue: String) {
        var cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty else { return nil }

        // Strip build metadata (+...)
        if let plusIndex = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIndex])
        }

        let dashParts = cleaned.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreString = String(dashParts[0])
        let prereleasePart: String? = dashParts.count > 1
            ? String(dashParts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        if let prereleasePart, prereleasePart.isEmpty {
            return nil
        }

        let numberParts = coreString.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(numberParts.count) else {
            return nil
        }
        var parsedNumbers: [Int] = []
        for part in numberParts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let num = Int(part) else {
                return nil
            }
            parsedNumbers.append(num)
        }

        self.major = parsedNumbers[0]
        self.minor = parsedNumbers[1]
        self.patch = parsedNumbers.count >= 3 ? parsedNumbers[2] : 0
        self.prerelease = prereleasePart
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (.some, nil):
            return true
        case (nil, .some):
            return false
        case let (.some(lPre), .some(rPre)):
            return lPre.localizedStandardCompare(rPre) == .orderedAscending
        }
    }
}

enum UpdateSecurityValidator {
    static let githubRepoSlug = "Kulturban/supernote-obsidian-sync"
    static let releasesPageURL = URL(string: "https://github.com/Kulturban/supernote-obsidian-sync/releases")!
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/Kulturban/supernote-obsidian-sync/releases/latest")!
    static let allowedReleaseDownloadPrefix = "https://github.com/Kulturban/supernote-obsidian-sync/releases/download/"
    static let allowedTarballPrefix = "https://github.com/Kulturban/supernote-obsidian-sync/archive/refs/tags/"

    private static let allowedRedirectHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "codeload.github.com"
    ]

    static func isAllowedGitHubAssetURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else {
            return false
        }
        return url.absoluteString.hasPrefix(allowedReleaseDownloadPrefix)
    }

    static func isAllowedTarballURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else {
            return false
        }
        return url.absoluteString.hasPrefix(allowedTarballPrefix)
    }

    static func isAllowedRedirectHost(_ host: String?) -> Bool {
        guard let host = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !host.isEmpty
        else {
            return false
        }
        return allowedRedirectHosts.contains(host)
    }

    static func parseSHA256Sums(_ content: String, expectedFilename: String) -> String? {
        let targetName = URL(fileURLWithPath: expectedFilename).lastPathComponent
        guard !targetName.isEmpty else { return nil }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            // Standard `shasum -a 256` format: "<64-hex>  filename" or "<64-hex> *filename"
            // Also accept bare 64-hex file (single-file `.sha256` asset) when line has only hash
            let tokens = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard let firstToken = tokens.first else { continue }
            let hash = String(firstToken).lowercased()
            guard isValidSHA256Hex(hash) else { continue }

            if tokens.count == 1 {
                // Only accept single-token format if the entire non-empty checksum file has 1 hash line
                let nonEmptyLines = content
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                if nonEmptyLines.count == 1 {
                    return hash
                }
                continue
            }

            var fileToken = String(tokens[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if fileToken.hasPrefix("*") {
                fileToken.removeFirst()
            }
            let baseName = URL(fileURLWithPath: fileToken).lastPathComponent
            if baseName == targetName {
                return hash
            }
        }
        return nil
    }

    static func isValidSHA256Hex(_ candidate: String) -> Bool {
        guard candidate.count == 64 else { return false }
        for scalar in candidate.unicodeScalars {
            switch scalar.value {
            case 48...57, 97...102: // 0-9, a-f
                continue
            default:
                return false
            }
        }
        return true
    }
}
