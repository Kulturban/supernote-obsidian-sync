import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

private func runUpdateAndAdvisorTests() {
    // 1. SemanticVersion numeric comparisons
    let v095 = SemanticVersion(rawValue: "0.9.5")
    let v014 = SemanticVersion(rawValue: "v0.14.0")
    let v015 = SemanticVersion(rawValue: "0.15")
    let v015Tagged = SemanticVersion(rawValue: "V0.15.0")
    let v016 = SemanticVersion(rawValue: "0.16.0")
    let v015Beta = SemanticVersion(rawValue: "0.15.0-beta.1")
    let v015Beta2 = SemanticVersion(rawValue: "0.15.0-beta.2")

    expect(v095 != nil && v014 != nil && v015 != nil && v015Tagged != nil && v016 != nil, "Valid versions parse cleanly")
    expect(v095! < v014!, "0.9.5 < 0.14.0")
    expect(v014! < v015!, "0.14.0 < 0.15.0")
    expect(v015! < v016!, "0.15.0 < 0.16.0")
    expect(v015! == v015Tagged!, "0.15 == V0.15.0")
    expect(v015Beta! < v015!, "prerelease < release")
    expect(v015Beta! < v015Beta2!, "beta.1 < beta.2")

    expect(SemanticVersion(rawValue: "") == nil, "Empty version rejected")
    expect(SemanticVersion(rawValue: "abc") == nil, "Non-numeric version rejected")
    expect(SemanticVersion(rawValue: "0.15.0-") == nil, "Trailing dash rejected")
    expect(SemanticVersion(rawValue: "1") == nil, "Single segment rejected")

    // 2. SHA256SUMS parsing
    let validHashA = String(repeating: "a", count: 64)
    let validHashB = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    let sumManifest = """
    # GitHub release checksums
    \(validHashA)  Supsidian-0.14.0-macOS.zip
    \(validHashB) *dist/Supsidian-0.15.0-macOS.zip
    badhash  Supsidian-0.15.0-macOS.zip
    """
    expect(
        UpdateSecurityValidator.parseSHA256Sums(sumManifest, expectedFilename: "Supsidian-0.14.0-macOS.zip") == validHashA,
        "Standard two-space checksum entry matches"
    )
    expect(
        UpdateSecurityValidator.parseSHA256Sums(sumManifest, expectedFilename: "Supsidian-0.15.0-macOS.zip") == validHashB,
        "Binary asterisk entry with path prefix matches basename"
    )
    expect(
        UpdateSecurityValidator.parseSHA256Sums(sumManifest, expectedFilename: "Other.zip") == nil,
        "Missing file returns nil"
    )
    expect(
        UpdateSecurityValidator.parseSHA256Sums("short  Supsidian-0.15.0-macOS.zip", expectedFilename: "Supsidian-0.15.0-macOS.zip") == nil,
        "Invalid hash length rejected"
    )
    expect(
        UpdateSecurityValidator.parseSHA256Sums(validHashB, expectedFilename: "Supsidian-0.15.0-macOS.zip") == validHashB,
        "Single-line .sha256 file supported"
    )

    // 3. GitHub URL security allowlist
    let goodAsset = URL(string: "https://github.com/Kulturban/supernote-obsidian-sync/releases/download/v0.15.0/Supsidian-0.15.0-macOS.zip")!
    let evilRepo = URL(string: "https://github.com/evil/supernote-obsidian-sync/releases/download/v0.15.0/Supsidian-0.15.0-macOS.zip")!
    let httpAsset = URL(string: "http://github.com/Kulturban/supernote-obsidian-sync/releases/download/v0.15.0/Supsidian-0.15.0-macOS.zip")!
    let otherDomain = URL(string: "https://example.com/Supsidian-0.15.0-macOS.zip")!
    expect(UpdateSecurityValidator.isAllowedGitHubAssetURL(goodAsset), "Official GitHub release URL allowed")
    expect(!UpdateSecurityValidator.isAllowedGitHubAssetURL(evilRepo), "Foreign repo rejected")
    expect(!UpdateSecurityValidator.isAllowedGitHubAssetURL(httpAsset), "Non-HTTPS URL rejected")
    expect(!UpdateSecurityValidator.isAllowedGitHubAssetURL(otherDomain), "Arbitrary domain rejected")

    expect(UpdateSecurityValidator.isAllowedRedirectHost("objects.githubusercontent.com"), "GitHub CDN allowed")
    expect(!UpdateSecurityValidator.isAllowedRedirectHost("evil.example.com"), "Unknown redirect host rejected")

    // 4. Local Model Advisor RAM tiers & catalog integrity
    expect(MacMemoryTier.tier(forMemoryGB: 8) == .ram8GB, "8 GB -> ram8GB")
    expect(MacMemoryTier.tier(forMemoryGB: 16) == .ram16GB, "16 GB -> ram16GB")
    expect(MacMemoryTier.tier(forMemoryGB: 24) == .ram24To32GB, "24 GB -> ram24To32GB")
    expect(MacMemoryTier.tier(forMemoryGB: 32) == .ram24To32GB, "32 GB -> ram24To32GB")
    expect(MacMemoryTier.tier(forMemoryGB: 64) == .ram64PlusGB, "64 GB -> ram64PlusGB")
    expect(MacMemoryTier.tier(forMemoryGB: 128) == .ram64PlusGB, "128 GB -> ram64PlusGB")

    let supportedPrefixes = ["qwen3.5", "qwen3-vl", "gemma4"]
    for tier in MacMemoryTier.allCases {
        let items = LocalModelCatalog.recommendations(for: tier)
        expect(!items.isEmpty, "Tier \(tier.rawValue) has recommendations")
        expect(items.filter(\.isTopPickForTier).count == 1, "Tier \(tier.rawValue) has exactly 1 top pick")
        for item in items {
            let lower = item.tag.lowercased()
            expect(
                supportedPrefixes.contains(where: { lower.hasPrefix($0) }),
                "Catalog tag \(item.tag) matches backend native-vision families"
            )
        }
    }

    let installed: Set<String> = ["qwen3.5:9b", "qwen3-vl:8b-instruct", "gemma4:latest"]
    expect(LocalModelCatalog.isModelInstalled("qwen3.5:9b", installedModels: installed), "Exact installed match")
    expect(!LocalModelCatalog.isModelInstalled("qwen3.5:4b", installedModels: installed), "Different tag not treated as installed")
    expect(LocalModelCatalog.isModelInstalled("gemma4", installedModels: installed), "Implicit :latest match")

    let parsedTagsURL = LocalModelCatalog.ollamaTagsURL(from: "http://127.0.0.1:11434/api/generate")
    expect(parsedTagsURL?.absoluteString == "http://127.0.0.1:11434/api/tags", "Ollama /api/tags URL derived cleanly")

    print("All Update & LocalModelAdvisor tests passed!")
}

@main
struct UpdateAndAdvisorTestRunner {
    static func main() {
        runUpdateAndAdvisorTests()
    }
}
