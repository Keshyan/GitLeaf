import Foundation

/// Version, build number, and git commit shown in About and in the adapter log header.
/// Missing Info.plist keys stay as an em dash so the UI never invents a version.
public struct AppBuildInfo: Equatable, Sendable {
    public static let missing = "—"

    public let marketingVersion: String
    public let buildNumber: String
    public let gitCommit: String

    public init(marketingVersion: String?, buildNumber: String?, gitCommit: String?) {
        self.marketingVersion = Self.filled(marketingVersion)
        self.buildNumber = Self.filled(buildNumber)
        self.gitCommit = Self.filled(gitCommit)
    }

    public static var current: AppBuildInfo { reading() }

    public static func reading(bundle: Bundle = .main) -> AppBuildInfo {
        AppBuildInfo(
            marketingVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            buildNumber: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            gitCommit: bundle.object(forInfoDictionaryKey: "GitCommit") as? String
        )
    }

    /// `v1.1.2 (build 12, abc1234)`
    public var display: String {
        "v\(marketingVersion) (build \(buildNumber), \(gitCommit))"
    }

    public var logHeader: String {
        "GitLeaf \(display)"
    }

    private static func filled(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "$(" || trimmed.hasPrefix("$(") { return missing }
        return trimmed
    }
}
