import Foundation

enum OllamaModelQueryResult: Equatable {
    case available(Set<String>)
    case ollamaNotInstalled
    case ollamaNotRunning
}

enum MacMemoryTier: String, CaseIterable, Identifiable {
    case ram8GB
    case ram16GB
    case ram24To32GB
    case ram64PlusGB

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ram8GB:
            return "8 GB Memory"
        case .ram16GB:
            return "16 GB Memory"
        case .ram24To32GB:
            return "24–32 GB Memory"
        case .ram64PlusGB:
            return "64+ GB Memory"
        }
    }

    var summary: String {
        switch self {
        case .ram8GB:
            return "Compact 4B-class vision models fit alongside macOS and Obsidian without heavy swap."
        case .ram16GB:
            return "Balanced 8B–9B models deliver strong handwriting accuracy with 'Unload After Each Note' enabled."
        case .ram24To32GB:
            return "Comfortable headroom for 12B models on messy cursive and dense structured pages."
        case .ram64PlusGB:
            return "Run flagship 26B–27B local models completely on-device with ample memory margin."
        }
    }

    static func tier(forMemoryGB gb: Int) -> MacMemoryTier {
        if gb <= 10 {
            return .ram8GB
        }
        if gb <= 20 {
            return .ram16GB
        }
        if gb <= 48 {
            return .ram24To32GB
        }
        return .ram64PlusGB
    }
}

struct MacHardwareProfile: Equatable {
    let memoryGB: Int
    let isAppleSilicon: Bool
    let cpuBrand: String

    var recommendedTier: MacMemoryTier {
        MacMemoryTier.tier(forMemoryGB: memoryGB)
    }

    var architectureLabel: String {
        if isAppleSilicon {
            return cpuBrand.isEmpty ? "Apple Silicon" : cpuBrand
        }
        return cpuBrand.isEmpty ? "Intel Mac" : cpuBrand
    }

    var memoryLabel: String {
        isAppleSilicon ? "\(memoryGB) GB Unified Memory" : "\(memoryGB) GB RAM"
    }

    static func current() -> MacHardwareProfile {
        let bytes = ProcessInfo.processInfo.physicalMemory
        let gb = max(1, Int((Double(bytes) / 1_073_741_824.0).rounded()))

        var arm64Flag: Int32 = 0
        var armSize = MemoryLayout<Int32>.size
        let isArm64 = sysctlbyname("hw.optional.arm64", &arm64Flag, &armSize, nil, 0) == 0 && arm64Flag == 1

        var brandBuffer = [CChar](repeating: 0, count: 256)
        var brandSize = brandBuffer.count
        let brandString: String
        if sysctlbyname("machdep.cpu.brand_string", &brandBuffer, &brandSize, nil, 0) == 0 {
            brandString = String(cString: brandBuffer).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            brandString = ""
        }

        return MacHardwareProfile(
            memoryGB: gb,
            isAppleSilicon: isArm64 || brandString.lowercased().contains("apple"),
            cpuBrand: brandString
        )
    }
}

struct LocalOllamaModelRecommendation: Identifiable, Equatable {
    let tag: String
    let tier: MacMemoryTier
    let isTopPickForTier: Bool
    let approxDownloadSize: String
    let speedProfile: String
    let handwritingProfile: String
    let bestFor: String

    var id: String { "\(tier.rawValue)::\(tag)" }
}

enum LocalModelCatalog {
    static let recommendations: [LocalOllamaModelRecommendation] = [
        // 8 GB Tier
        LocalOllamaModelRecommendation(
            tag: "qwen3.5:4b",
            tier: .ram8GB,
            isTopPickForTier: true,
            approxDownloadSize: "~3–4 GB download",
            speedProfile: "Fast per page",
            handwritingProfile: "Solid everyday notes",
            bestFor: "Default choice for 8 GB Macs keeping macOS and Obsidian responsive."
        ),
        LocalOllamaModelRecommendation(
            tag: "gemma4:e4b",
            tier: .ram8GB,
            isTopPickForTier: false,
            approxDownloadSize: "~4–5 GB download",
            speedProfile: "Fast per page",
            handwritingProfile: "Clean printed & block text",
            bestFor: "Compact Gemma 4 multimodal alternative with low memory footprint."
        ),
        LocalOllamaModelRecommendation(
            tag: "qwen3-vl:4b-instruct",
            tier: .ram8GB,
            isTopPickForTier: false,
            approxDownloadSize: "~2.5–3 GB download",
            speedProfile: "Very fast",
            handwritingProfile: "Basic clean notes",
            bestFor: "Lightest footprint when memory headroom is tight."
        ),

        // 16 GB Tier
        LocalOllamaModelRecommendation(
            tag: "qwen3.5:9b",
            tier: .ram16GB,
            isTopPickForTier: true,
            approxDownloadSize: "~6–7 GB download",
            speedProfile: "Balanced speed",
            handwritingProfile: "Strong handwriting & tables",
            bestFor: "Supsidian default: best balance of accuracy and speed on 16 GB Macs."
        ),
        LocalOllamaModelRecommendation(
            tag: "qwen3-vl:8b-instruct",
            tier: .ram16GB,
            isTopPickForTier: false,
            approxDownloadSize: "~5–6 GB download",
            speedProfile: "Balanced speed",
            handwritingProfile: "Good structured notes",
            bestFor: "Proven non-thinking 8B instruct variant when you want smaller weights."
        ),
        LocalOllamaModelRecommendation(
            tag: "gemma4:12b",
            tier: .ram16GB,
            isTopPickForTier: false,
            approxDownloadSize: "~8–9 GB download",
            speedProfile: "Slower (tight memory)",
            handwritingProfile: "Very high handwriting accuracy",
            bestFor: "Useful as a Fallback Model for difficult cursive; close heavy apps on 16 GB."
        ),

        // 24–32 GB Tier
        LocalOllamaModelRecommendation(
            tag: "gemma4:12b",
            tier: .ram24To32GB,
            isTopPickForTier: true,
            approxDownloadSize: "~8–9 GB download",
            speedProfile: "Moderate speed",
            handwritingProfile: "Very high handwriting accuracy",
            bestFor: "Comfortable 12B choice on 24–32 GB Macs for dense cursive and tables."
        ),
        LocalOllamaModelRecommendation(
            tag: "qwen3.5:9b",
            tier: .ram24To32GB,
            isTopPickForTier: false,
            approxDownloadSize: "~6–7 GB download",
            speedProfile: "Fast turnaround",
            handwritingProfile: "Strong handwriting & tables",
            bestFor: "Faster bulk syncing when you want quick per-page turnaround."
        ),
        LocalOllamaModelRecommendation(
            tag: "qwen3.5:27b",
            tier: .ram24To32GB,
            isTopPickForTier: false,
            approxDownloadSize: "~17–19 GB download",
            speedProfile: "Slow (32 GB+ advised)",
            handwritingProfile: "Flagship handwriting precision",
            bestFor: "High-precision option on 32 GB Macs if few other heavy apps are open."
        ),

        // 64+ GB Tier
        LocalOllamaModelRecommendation(
            tag: "qwen3.5:27b",
            tier: .ram64PlusGB,
            isTopPickForTier: true,
            approxDownloadSize: "~17–19 GB download",
            speedProfile: "Moderate on Pro/Max/Ultra",
            handwritingProfile: "Flagship handwriting precision",
            bestFor: "Top accuracy on complex handwriting, dense layouts, and mixed math/tables."
        ),
        LocalOllamaModelRecommendation(
            tag: "gemma4:26b",
            tier: .ram64PlusGB,
            isTopPickForTier: false,
            approxDownloadSize: "~17–19 GB download",
            speedProfile: "Moderate on Pro/Max/Ultra",
            handwritingProfile: "Very strong cursive & prose",
            bestFor: "Large Gemma 4 multimodal alternative with abundant 64+ GB headroom."
        ),
    ]

    static func recommendations(for tier: MacMemoryTier) -> [LocalOllamaModelRecommendation] {
        recommendations.filter { $0.tier == tier }
    }

    static func orderedTiers(prioritizing recommendedTier: MacMemoryTier) -> [MacMemoryTier] {
        let rest = MacMemoryTier.allCases.filter { $0 != recommendedTier }
        return [recommendedTier] + rest
    }

    static func isModelInstalled(_ tag: String, installedModels: Set<String>) -> Bool {
        let target = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return false }

        let targetWithoutLatest = target.hasSuffix(":latest")
            ? String(target.dropLast(":latest".count))
            : target

        for rawInstalled in installedModels {
            let candidate = rawInstalled.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let candidateWithoutLatest = candidate.hasSuffix(":latest")
                ? String(candidate.dropLast(":latest".count))
                : candidate
            if candidate == target || candidateWithoutLatest == targetWithoutLatest && target.contains(":") == candidate.contains(":") {
                return true
            }
            if candidateWithoutLatest == target && !target.contains(":") {
                return true
            }
        }
        return false
    }

    static func ollamaTagsURL(from generateOrChatURL: String) -> URL? {
        let trimmed = generateOrChatURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateString = trimmed.isEmpty ? "http://localhost:11434" : trimmed
        guard var components = URLComponents(string: candidateString),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty
        else {
            return nil
        }

        components.path = "/api/tags"
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
