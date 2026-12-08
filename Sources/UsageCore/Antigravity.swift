import Foundation

/// Antigravity's own quota report, from its CLI: `agy usage --json`.
///
/// This is a different allowance from the Gemini app's (`Provider.gemini`,
/// read from gemini.google.com through CodexBar): Antigravity reports its
/// "Gemini Models" group with its own 5-hour and weekly buckets. The report
/// is answered from the signed-in account's quota without a model request
/// (it reports zero turns and zero tokens). Only the remaining fractions and
/// reset times are read; nothing else from the output is kept.
public struct AntigravityCLI: UsageProviding {
    private let executable: URL?

    public init(executable: URL? = Self.locate()) { self.executable = executable }

    public static func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy", "\(home)/.antigravity/bin/agy"]
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    public func fetch(_ provider: Provider) async throws -> UsageSnapshot {
        guard provider == .antigravity else { throw UsageIssue.unavailable }
        guard let url = executable ?? Self.locate() else { throw UsageIssue.antigravityCLI }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [url.deletingLastPathComponent().path, "/usr/bin", "/bin", env["PATH"] ?? ""].joined(separator: ":")
        let data = try await CodexBar.run(url, arguments: ["usage", "--json"], environment: env)
        return try Self.parse(data)
    }

    public static func parse(_ data: Data, now: Date = .now) throws -> UsageSnapshot {
        struct Bucket: Decodable { let id: String?; let window: String?; let remaining_fraction: Double?; let reset_time: String? }
        struct Group: Decodable { let name: String; let buckets: [Bucket]? }
        struct Payload: Decodable {
            struct Command: Decodable { struct DataPart: Decodable { let groups: [Group]? }; let data: DataPart? }
            let status: String?
            let command: Command?
        }
        // The CLI may print a line before the JSON.
        guard let start = data.firstIndex(of: UInt8(ascii: "{")),
              let payload = try? JSONDecoder().decode(Payload.self, from: data[start...]) else { throw UsageIssue.invalidResponse }
        guard payload.status == "SUCCESS" else { throw UsageIssue.authentication }
        let iso = ISO8601DateFormatter()
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions.insert(.withFractionalSeconds)
        var windows: [UsageWindow] = []
        for group in payload.command?.data?.groups ?? [] where group.name.lowercased().contains("gemini") {
            for b in group.buckets ?? [] {
                guard let remaining = b.remaining_fraction else { continue }
                let (minutes, title): (Int?, String) = switch b.window {
                case "5h": (300, "5-hour")
                case "weekly": (10_080, "Weekly")
                default: (nil, b.id ?? "Quota")
                }
                let reset = b.reset_time.flatMap { iso.date(from: $0) ?? isoFractional.date(from: $0) }
                windows.append(UsageWindow(id: b.id ?? title, title: title, used: (1 - max(0, min(1, remaining))) * 100, minutes: minutes, reset: reset))
            }
        }
        guard !windows.isEmpty else { throw UsageIssue.unavailable }
        return UsageSnapshot(windows: windows, updated: now, plan: nil)
    }
}

/// Sends each provider to the source that reports it.
public struct RoutedUsage: UsageProviding {
    let codexBar: any UsageProviding
    let antigravity: any UsageProviding
    public init(codexBar: any UsageProviding = CodexBar(), antigravity: any UsageProviding = AntigravityCLI()) {
        (self.codexBar, self.antigravity) = (codexBar, antigravity)
    }
    public func fetch(_ provider: Provider) async throws -> UsageSnapshot {
        provider == .antigravity ? try await antigravity.fetch(provider) : try await codexBar.fetch(provider)
    }
}

/// `status-v1.json`, next to the cache: written after every refresh attempt
/// so readers (Flow) can tell "needs you to reconnect" from "old". No
/// account names, no tokens: states and times only.
public struct UsageStatus: Codable, Equatable, Sendable {
    public struct Writer: Codable, Equatable, Sendable {
        public var pid: Int32
        public var version: String
        public var interval: Int
        public var lastAttempt: Date
        public init(pid: Int32, version: String, interval: Int, lastAttempt: Date) {
            (self.pid, self.version, self.interval, self.lastAttempt) = (pid, version, interval, lastAttempt)
        }
    }
    public struct ProviderStatus: Codable, Equatable, Sendable {
        public var state: String          // "fresh", "stale", "failing", "pending"
        public var issue: String?
        public var lastSuccess: Date?
        public var nextAttempt: Date?
        public init(state: String, issue: String?, lastSuccess: Date?, nextAttempt: Date?) {
            (self.state, self.issue, self.lastSuccess, self.nextAttempt) = (state, issue, lastSuccess, nextAttempt)
        }
    }
    public var writer: Writer
    public var providers: [String: ProviderStatus]

    public init(writer: Writer, providers: [String: ProviderStatus]) { (self.writer, self.providers) = (writer, providers) }

    /// Darwin notification posted after each cache or status write.
    public static let updatedNotification = "local.julgarfield.aiusage.updated"
    /// Distributed notification other apps post to ask for a refresh (subject to backoff).
    public static let refreshRequest = "local.julgarfield.aiusage.refresh"

    public func save(to url: URL) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try e.encode(self).write(to: url, options: .atomic)
    }

    public static func load(from url: URL) -> UsageStatus? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return (try? Data(contentsOf: url)).flatMap { try? d.decode(UsageStatus.self, from: $0) }
    }
}
