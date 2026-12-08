import Foundation

public enum Provider: String, CaseIterable, Codable, Identifiable, Sendable {
    case codex, claude, gemini

    public var id: Self { self }
    public var name: String {
        switch self {
        case .codex: "ChatGPT"
        case .claude: "Claude"
        case .gemini: "Gemini"
        }
    }

    public var tier: String {
        switch self {
        case .codex: "Plus"
        case .claude: "Pro"
        case .gemini: "Google AI Pro"
        }
    }

    public var scope: String {
        switch self {
        case .codex: "Codex-reported allowance"
        case .claude: "Claude & Claude Code"
        case .gemini: "Gemini consumer app"
        }
    }

    public var accountPage: URL {
        switch self {
        case .codex: URL(string: "https://chatgpt.com/codex/settings/usage")!
        case .claude: URL(string: "https://claude.ai/settings/usage")!
        case .gemini: URL(string: "https://gemini.google.com/usage")!
        }
    }

    public var setup: String {
        switch self {
        case .codex: "Run codex login in Terminal and choose Sign in with ChatGPT."
        case .claude: "Run claude auth login and choose your Claude subscription, or sign in to claude.ai in a supported browser."
        case .gemini: "Sign in to the Gemini usage page in a supported browser with your Google AI Pro account. If needed, configure Gemini app cookies in CodexBar."
        }
    }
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

    public func countdown(at now: Date) -> String {
        guard let reset else { return "Reset time unavailable" }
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

    public init(windows: [UsageWindow], updated: Date, plan: String? = nil) {
        self.windows = windows
        self.updated = updated
        self.plan = plan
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
    case missingCLI, authentication, chromeProfileAccess, geminiBrowserVerification, rateLimited, offline, timeout, invalidResponse, unavailable

    public var title: String {
        switch self {
        case .missingCLI: "CodexBar required"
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
