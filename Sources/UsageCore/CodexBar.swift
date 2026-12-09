import Foundation

public struct CodexBar: UsageProviding {
    public static let releasePage = URL(string: "https://github.com/steipete/CodexBar/releases")!
    public static let providerGuide = URL(string: "https://github.com/steipete/CodexBar/blob/v0.85.0/docs/providers.md")!
    // These integrations can send a model request while checking limits.
    private static let providersWithInferenceProbes: Set<String> = ["azureopenai", "doubao"]
    private let executable: URL?

    public init(executable: URL? = Self.locate()) {
        self.executable = executable
    }

    public static func locate() -> URL? {
        let fm = FileManager.default
        let bin = ["codexbar", "CodexBarCLI"]
        let directories = [
            "/opt/homebrew/bin", "/usr/local/bin",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
            "/Applications/CodexBar.app/Contents/MacOS",
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/CodexBar.app/Contents/MacOS").path,
        ]
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/CodexBar/CodexBarCLI")
        let candidates = [bundled.path] + directories.flatMap { path in bin.map { "\(path)/\($0)" } }
        return candidates.first(where: fm.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    public func fetch(_ provider: Provider) async throws -> UsageSnapshot {
        // Recheck discovery so installing an external copy does not require relaunch.
        guard let url = executable ?? Self.locate() else { throw UsageIssue.missingCLI }
        guard !Self.providersWithInferenceProbes.contains(provider.rawValue) else { throw UsageIssue.unavailable }
        switch provider {
        case .codex:
            do {
                return try await Self.fetch(provider, source: "oauth", using: url)
            } catch let issue as UsageIssue where [.authentication, .unavailable].contains(issue) {
                return try await Self.fetch(provider, source: "web", using: url)
            }
        case .claude:
            do {
                return try await Self.fetch(provider, source: "oauth", using: url)
            } catch let issue as UsageIssue where [.authentication, .unavailable].contains(issue) {
                do {
                    return try await Self.fetchClaudeCode(using: url)
                } catch let issue as UsageIssue where issue != .rateLimited && issue != .missingCLI {
                    // Claude Code may be absent or unable to read usage. Try the browser session.
                }
                return try await Self.fetch(provider, source: "web", using: url)
            }
        case .gemini:
            return try await Self.fetch(provider, source: "web", using: url)
        default:
            return try await Self.fetch(provider, source: nil, using: url)
        }
    }

    public func listProviders() async throws -> [ProviderOption] {
        guard let url = executable ?? Self.locate() else { throw UsageIssue.missingCLI }
        let data = try await Self.run(url, arguments: ["config", "providers", "--format", "json"],
                                      environment: ProcessInfo.processInfo.environment)
        struct Entry: Decodable {
            let provider: String
            let displayName: String
        }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            throw UsageIssue.invalidResponse
        }
        var seen = Set<Provider>()
        return entries.compactMap { entry in
            guard let provider = Provider(rawValue: entry.provider), seen.insert(provider).inserted,
                  !Self.providersWithInferenceProbes.contains(provider.rawValue) else { return nil }
            let name = Provider.builtIns.contains(provider) ? provider.name : entry.displayName
            return ProviderOption(id: provider, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func fetchClaudeCode(using url: URL) async throws -> UsageSnapshot {
        let snapshot = try await fetch(.claude, source: "cli", using: url)
        guard let session = snapshot.shortTerm, session.used > 0, session.reset == nil else {
            return snapshot
        }

        // The CLI can return the quota before its reset time is available in the terminal output.
        let retry = try? await fetch(.claude, source: "cli", using: url)
        try Task.checkCancellation()
        if let retry, retry.shortTerm?.reset != nil { return retry }
        return snapshot
    }

    private static func fetch(_ provider: Provider, source: String?, using url: URL) async throws -> UsageSnapshot {
        try Task.checkCancellation()
        var environment = ProcessInfo.processInfo.environment
        if provider == .gemini, let resources = Bundle.main.resourceURL,
           url.path == resources.appendingPathComponent("CodexBar/CodexBarCLI").path,
           let config = Bundle.main.url(forResource: "GeminiBrowserConfig", withExtension: "json") {
            environment["CODEXBAR_CONFIG"] = config.path
        }
        var arguments = ["usage", "--provider", provider.rawValue]
        if let source { arguments += ["--source", source] }
        arguments += ["--json-only", "--log-level", "error", "--web-timeout", "12"]
        let data = try await run(url, arguments: arguments, environment: environment)
        try Task.checkCancellation()
        return try parse(data, for: provider)
    }

    static func run(_ url: URL, arguments: [String], environment: [String: String]) async throws -> Data {
        try await runProcess(url, arguments: arguments, environment: environment).stdout
    }

    static func runProcess(
        _ url: URL,
        arguments: [String],
        environment: [String: String],
        workingDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 18
    ) async throws -> (stdout: Data, stderr: Data, exitCode: Int32) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                let exited = DispatchSemaphore(value: 0)
                process.executableURL = url
                process.arguments = arguments
                process.environment = environment
                if let workingDirectory { process.currentDirectoryURL = workingDirectory }
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.terminationHandler = { _ in exited.signal() }
                do { try process.run() } catch {
                    continuation.resume(throwing: UsageIssue.missingCLI)
                    return
                }

                // Drain stdout and stderr concurrently with the deadline, keeping raw output only in memory.
                func drain(_ handle: FileHandle, limit: Int) -> Task<Data, Error> {
                    Task.detached(priority: .utility) {
                        var data = Data()
                        while let chunk = try handle.read(upToCount: 8192), !chunk.isEmpty {
                            guard data.count + chunk.count <= limit else {
                                try? handle.close()
                                throw UsageIssue.invalidResponse
                            }
                            data.append(chunk)
                        }
                        return data
                    }
                }
                let stdoutReader = drain(stdoutPipe.fileHandleForReading, limit: 1_048_576)
                let stderrReader = drain(stderrPipe.fileHandleForReading, limit: 65_536)

                guard exited.wait(timeout: .now() + timeoutSeconds) == .success else {
                    process.terminate()
                    if exited.wait(timeout: .now() + 1) == .timedOut, process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                    stdoutReader.cancel()
                    stderrReader.cancel()
                    continuation.resume(throwing: UsageIssue.timeout)
                    return
                }
                let status = process.terminationStatus
                Task.detached {
                    do {
                        let out = try await stdoutReader.value
                        let err = (try? await stderrReader.value) ?? Data()
                        continuation.resume(returning: (out, err, status))
                    } catch {
                        continuation.resume(throwing: UsageIssue.invalidResponse)
                    }
                }
            }
        }
    }

    public static func parse(_ data: Data, for provider: Provider) throws -> UsageSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions.insert(.withFractionalSeconds)
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions.remove(.withFractionalSeconds)
            guard let date = formatter.date(from: value) else { throw UsageIssue.invalidResponse }
            return date
        }
        guard let entries = try? decoder.decode([Payload].self, from: data) else { throw UsageIssue.invalidResponse }
        let matches = entries.filter { $0.provider == provider.rawValue }
        guard matches.count == 1, let entry = matches.first else {
            if let error = entries.first(where: { $0.provider == "cli" })?.error {
                throw issue(from: error.message)
            }
            throw UsageIssue.invalidResponse
        }
        if let error = entry.error { throw issue(from: error.message) }
        let acceptedSources: Set<String>? = switch provider {
        case .codex: ["oauth", "openai-web"]
        case .claude: ["oauth", "claude", "cli", "web"]
        case .gemini: ["gemini app"]
        default: nil
        }
        if let acceptedSources, !acceptedSources.contains(entry.source.lowercased()) {
            throw UsageIssue.invalidResponse
        }
        guard let usage = entry.usage else { throw UsageIssue.unavailable }

        let slots: [(String, RawWindow?, String?, String)] = [
            ("primary", usage.primary, entry.rateWindowLabels?.primary, "Current window"),
            ("secondary", usage.secondary, entry.rateWindowLabels?.secondary, "Second window"),
            ("tertiary", usage.tertiary, entry.rateWindowLabels?.tertiary, "Additional quota"),
        ]
        let preferTitle = acceptedSources == nil
        var windows = slots.compactMap { id, raw, label, fallback in
            raw?.normalized(id: id, label: label, fallback: fallback, preferTitle: preferTitle)
        }
        for (index, extra) in (usage.extraRateWindows ?? []).enumerated() where extra.usageKnown != false {
            if let window = extra.window.normalized(id: "extra-\(index)", label: extra.title, fallback: "Additional quota",
                                                    preferTitle: true) {
                windows.append(window)
            }
        }
        guard !windows.isEmpty else { throw UsageIssue.unavailable }
        let rawPlan = usage.planObservation?.rawPlan ?? usage.identity?.loginMethod ?? usage.loginMethod
        let confidence: DataConfidence? = switch usage.dataConfidence?.lowercased() {
        case "exact", "percentonly": .authoritative
        case "estimated": .estimated
        case "unknown": nil
        default: acceptedSources != nil ? .authoritative : nil
        }
        return UsageSnapshot(windows: windows, updated: usage.updatedAt, plan: plan(rawPlan), confidence: confidence)
    }

    private static func plan(_ raw: String?) -> String? {
        switch raw?.lowercased() {
        case "plus", "chatgpt plus": "Plus"
        case "pro", "claude pro": "Pro"
        case "google ai pro", "ai pro": "Google AI Pro"
        case "free": "Free"
        case "max", "claude max": "Max"
        case "ultra": "Ultra"
        case "google ai ultra": "Google AI Ultra"
        case "team": "Team"
        case "business": "Business"
        case "enterprise": "Enterprise"
        default: nil
        }
    }

    static func issue(from message: String) -> UsageIssue {
        let message = message.lowercased()
        func mentions(_ terms: [String]) -> Bool { terms.contains(where: message.contains) }
        if message.contains("cannot read chrome") && message.contains("files & folders") { return .chromeProfileAccess }
        if message.contains("google requires browser verification") { return .geminiBrowserVerification }
        if mentions(["429", "rate limit", "too many requests", "resource_exhausted", "quota exceeded"]) { return .rateLimited }
        if mentions(["timed out", "timeout", "deadline exceeded"]) { return .timeout }
        if mentions(["offline", "internet connection", "network", "could not connect", "could not find the server",
                     "connection refused", "no such host", "dial tcp", "tls", "unexpected eof"]) { return .offline }
        if mentions(["sign in", "signed out", "log in", "login", "cookie", "credential", "keychain",
                     "401", "403", "unauthorized", "unauthenticated", "token expired"]) {
            return .authentication
        }
        if mentions(["unknown option", "unknown source", "unsupported", "parse", "decod", "invalid response", "response changed", "unrecognized"]) {
            return .invalidResponse
        }
        return .unavailable
    }
}

private struct Payload: Decodable {
    let provider: String
    let source: String
    let usage: RawUsage?
    let rateWindowLabels: Labels?
    let error: Failure?

    struct Failure: Decodable { let message: String }
    struct Labels: Decodable {
        let primary: String?
        let secondary: String?
        let tertiary: String?
    }
}

private struct RawUsage: Decodable {
    let primary: RawWindow?
    let secondary: RawWindow?
    let tertiary: RawWindow?
    let extraRateWindows: [Extra]?
    let updatedAt: Date
    let dataConfidence: String?
    let planObservation: Plan?
    let identity: Identity?
    let loginMethod: String?

    struct Extra: Decodable {
        let title: String
        let usageKnown: Bool?
        let window: RawWindow
    }

    struct Plan: Decodable { let rawPlan: String? }
    struct Identity: Decodable { let loginMethod: String? }
}

private struct RawWindow: Decodable {
    let usedPercent: Double?
    let title: String?
    let windowMinutes: Int?
    let resetsAt: Date?
    let isSyntheticPlaceholder: Bool?

    func normalized(id: String, label: String?, fallback: String, preferTitle: Bool) -> UsageWindow? {
        guard isSyntheticPlaceholder != true, let usedPercent, usedPercent.isFinite, usedPercent >= 0 else { return nil }
        let minutes = windowMinutes.flatMap { $0 > 0 ? $0 : nil }
        let title = title ?? label ?? fallback
        let display: String
        if (preferTitle || id == "tertiary"), title != fallback {
            display = title
        } else {
            switch minutes {
            case 300: display = "5-hour"
            case 10_080: display = "Weekly"
            case let duration?: display = duration.isMultiple(of: 60) ? "\(duration / 60)-hour" : "\(duration)-minute"
            case nil: display = title
            }
        }
        return UsageWindow(id: id, title: String(display.prefix(64)), used: usedPercent, minutes: minutes, reset: resetsAt)
    }
}
