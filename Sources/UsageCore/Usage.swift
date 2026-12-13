import Foundation

public struct Provider: RawRepresentable, Codable, Hashable, Identifiable, Sendable {
    public let rawValue: String
    public static let codex = Self(rawValue: "codex")!
    public static let claude = Self(rawValue: "claude")!
    public static let gemini = Self(rawValue: "gemini")!
    /// Antigravity's "Gemini Models" quota: a separate allowance from the Gemini app.
    public static let antigravity = Self(rawValue: "antigravity")!
    public static let builtIns: [Self] = [.codex, .claude, .gemini, .antigravity]

    public init?(rawValue: String) {
        guard rawValue.range(of: #"^[a-z0-9][a-z0-9_-]{0,63}$"#, options: .regularExpression) != nil,
              !["all", "both", "cli"].contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    public var id: Self { self }
    public var name: String {
        switch self {
        case .codex: "ChatGPT"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .antigravity: "Antigravity"
        default: rawValue
        }
    }

    public var scope: String {
        switch self {
        case .codex: "Codex-reported allowance"
        case .claude: "Claude & Claude Code"
        case .gemini: "Gemini consumer app"
        case .antigravity: "Antigravity's Gemini Models quota (separate from the Gemini app)"
        default: "CodexBar-reported usage"
        }
    }

    public var accountPage: URL? {
        switch self {
        case .codex: URL(string: "https://chatgpt.com/codex/settings/usage")
        case .claude: URL(string: "https://claude.ai/settings/usage")
        case .gemini: URL(string: "https://gemini.google.com/usage")
        default: nil
        }
    }

    public var setup: String {
        switch self {
        case .codex: "Open the usage page and sign in with your ChatGPT account. If the browser connection is unavailable, sign in to Codex."
        case .claude: "Open the usage page and sign in to Claude. If you use Claude Code, its sign-in also works."
        case .gemini: "Open the usage page and sign in with your Google AI account. Then refresh AI Usage."
        case .antigravity: "Install Antigravity's command-line tool (agy) and sign in. AI Usage reads its quota report, which makes no model request."
        default: "Follow the CodexBar setup guide for this provider, then refresh AI Usage."
        }
    }

    public var sourceDescription: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude"
        case .gemini: "Gemini app"
        case .antigravity: "Antigravity CLI"
        default: "CodexBar"
        }
    }
}

public struct ProviderOption: Codable, Identifiable, Sendable {
    public let id: Provider
    public let name: String

    public init(id: Provider, name: String) {
        self.id = id
        self.name = name
    }

    public static let builtIns = Provider.builtIns.map { Self(id: $0, name: $0.name) }
}

public enum DataConfidence: String, Codable, Equatable, Sendable {
    case authoritative
    case estimated
}

public struct UsageWindow: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let used: Double
    public let minutes: Int?
    public let reset: Date?

    public init(id: String, title: String, used: Double, minutes: Int?, reset: Date?) {
        self.id = id
        self.title = title
        self.used = min(100, max(0, used))
        self.minutes = minutes
        self.reset = reset
    }

    public func percent(remaining: Bool) -> Double { remaining ? 100 - used : used }

    public var startsWhenUsed: Bool {
        reset == nil && used == 0 && (minutes.map { $0 <= 10_080 } ?? false)
    }

    public func isExpired(at now: Date) -> Bool {
        reset.map { $0 <= now } ?? false
    }

    public func countdown(at now: Date) -> String {
        guard let reset else {
            return startsWhenUsed ? "Starts when used" : "Reset time unavailable"
        }
        let seconds = reset.timeIntervalSince(now)
        guard seconds > 0 else { return "Reset due" }
        let minutes = Int(ceil(seconds / 60))
        if minutes >= 1440 { return "Resets in \(minutes / 1440)d \((minutes % 1440) / 60)h" }
        if minutes >= 60 { return "Resets in \(minutes / 60)h \(minutes % 60)m" }
        return "Resets in \(minutes)m"
    }
}

public struct UsageSnapshot: Codable, Equatable, Sendable {
    public let windows: [UsageWindow]
    public let updated: Date
    public let plan: String?
    public let confidence: DataConfidence?

    public init(windows: [UsageWindow], updated: Date, plan: String? = nil, confidence: DataConfidence? = nil) {
        self.windows = windows
        self.updated = updated
        self.plan = plan
        self.confidence = confidence
    }

    public var weekly: UsageWindow? {
        windows.first { $0.minutes == 10_080 || $0.title.caseInsensitiveCompare("Weekly") == .orderedSame }
    }

    public var shortTerm: UsageWindow? {
        windows.first { $0.minutes == 300 } ?? windows.first {
            $0.id != weekly?.id && ($0.minutes.map { $0 < 10_080 } ?? ($0.id == "primary"))
        }
    }
}

public enum UsageIssue: Error, Equatable, Sendable {
    case missingCLI, antigravityCLI, authentication, chromeProfileAccess, geminiBrowserVerification, rateLimited, offline, timeout, invalidResponse, unavailable

    public var title: String {
        switch self {
        case .missingCLI: "CodexBar required"
        case .antigravityCLI: "Antigravity CLI required"
        case .authentication: "Sign-in required"
        case .chromeProfileAccess: "Chrome access required"
        case .geminiBrowserVerification: "Google verification required"
        case .rateLimited: "Rate limited"
        case .offline: "Network unavailable"
        case .timeout: "Request timed out"
        case .invalidResponse: "Unexpected response"
        case .unavailable: "Usage unavailable"
        }
    }

    public func detail(for provider: Provider) -> String {
        switch self {
        case .missingCLI: "Run make setup, then rebuild and reopen AI Usage, or install CodexBar."
        case .antigravityCLI: provider.setup
        case .authentication: provider.setup
        case .chromeProfileAccess: "In AI Usage Settings → Providers, choose the Chrome folder to allow Gemini refreshes."
        case .geminiBrowserVerification: "Google blocked this refresh. You can still check usage in your signed-in Chrome tab."
        case .rateLimited: "The provider asked us to slow down. Automatic refresh will retry later."
        case .offline: "Check your internet connection, then refresh."
        case .timeout: "CodexBar took too long to respond. Try again when the connection is stable."
        case .invalidResponse: "Update CodexBar and check the provider’s usage page if the problem continues."
        case .unavailable: "CodexBar did not return usable quota windows for this account."
        }
    }
}

public protocol UsageProviding: Sendable {
    func fetch(_ provider: Provider) async throws -> UsageSnapshot
}

public struct UsageCache: Sendable {
    private let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> [Provider: UsageSnapshot] {
        guard let data = try? Data(contentsOf: url),
              let snapshots = try? JSONDecoder().decode([String: UsageSnapshot].self, from: data)
        else { return [:] }
        return Dictionary(uniqueKeysWithValues: snapshots.compactMap { key, value in
            Provider(rawValue: key).map { ($0, value) }
        })
    }

    public func save(_ snapshots: [Provider: UsageSnapshot]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: snapshots.map { ($0.key.rawValue, $0.value) }))
        try data.write(to: url, options: .atomic)
    }
}
