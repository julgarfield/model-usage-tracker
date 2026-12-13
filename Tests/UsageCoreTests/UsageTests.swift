import Foundation
import Testing
@testable import UsageCore

struct UsageTests {
    @Test func dashboardPacksCardsInOrderAndFitsNarrowWindows() {
        let widths: [CardWidth] = [.standard, .wide, .standard, .fullRow, .wide]
        #expect(DashboardLayout.rows(widths: widths, columns: 3) == [[0, 1], [2], [3], [4]])
        #expect(DashboardLayout.rows(widths: widths, columns: 1) == [[0], [1], [2], [3], [4]])
        #expect(DashboardLayout.rows(widths: widths, columns: 4) == [[0, 1, 2], [3], [4]])
        #expect(DashboardLayout.rows(widths: [], columns: 3).isEmpty)
    }
    private func payload(_ usage: String, provider: Provider = .codex, source: String = "oauth") -> Data {
        Data("""
        [{"provider":"\(provider.rawValue)","source":"\(source)","account":"private@example.invalid",
          "usage":{"updatedAt":"2026-12-06T20:00:00Z",\(usage)}}]
        """.utf8)
    }

    @Test func parsesRealisticCodexSchema() throws {
        let snapshot = try CodexBar.parse(payload("""
        "primary":{"usedPercent":23.5,"windowMinutes":300,"resetsAt":"2026-12-06T21:05:00.123Z"},
        "secondary":{"usedPercent":150,"windowMinutes":10080},
        "extraRateWindows":[
          {"id":"model-a","title":"Spark weekly","window":{"usedPercent":44,"windowMinutes":10080}},
          {"id":"unknown","title":"Unknown","usageKnown":false,"window":{"usedPercent":100}}
        ],
        "planObservation":{"rawPlan":"plus"}
        """), for: .codex)
        #expect(snapshot.shortTerm?.title == "5-hour")
        #expect(snapshot.shortTerm?.used == 23.5)
        #expect(snapshot.shortTerm?.reset != nil)
        #expect(snapshot.weekly?.used == 100)
        #expect(snapshot.weekly?.percent(remaining: true) == 0)
        #expect(snapshot.windows.map(\.title) == ["5-hour", "Weekly", "Spark weekly"])
        #expect(snapshot.plan == "Plus")
    }

    @Test func excludesClaudePlaceholderAndPreservesRealZero() throws {
        let snapshot = try CodexBar.parse(payload("""
        "primary":{"usedPercent":0,"windowMinutes":300,"isSyntheticPlaceholder":true},
        "secondary":{"usedPercent":0,"windowMinutes":10080}
        """, provider: .claude, source: "web"), for: .claude)
        #expect(snapshot.shortTerm == nil)
        #expect(snapshot.weekly?.used == 0)
        #expect(snapshot.weekly?.percent(remaining: true) == 100)
    }

    @Test func preservesDifferentWindowLengths() throws {
        let snapshot = try CodexBar.parse(payload("""
        "primary":{"usedPercent":15,"windowMinutes":1440},
        "secondary":null
        """), for: .codex)
        #expect(snapshot.shortTerm?.title == "24-hour")
        #expect(snapshot.weekly == nil)
    }

    @Test func fetchesCodexUsageFromTheBrowserWithoutALocalCodexLogin() async throws {
        let cli = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cli) }
        try """
        #!/bin/sh
        case "$5" in
          oauth)
            echo '[{"provider":"codex","source":"oauth","error":{"message":"OAuth credentials missing"}}]'
            ;;
          web)
            echo '[{"provider":"codex","source":"openai-web","usage":{"updatedAt":"2026-12-06T20:00:00Z","primary":{"windowMinutes":300,"usedPercent":25}}}]'
            ;;
        esac
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let snapshot = try await CodexBar(executable: cli).fetch(.codex)
        #expect(snapshot.shortTerm?.used == 25)
    }

    @Test func fetchesClaudeCodeUsageWhenOAuthCredentialsChange() async throws {
        let cli = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cli) }
        try """
        #!/bin/sh
        case "$5" in
          oauth)
            echo '[{"provider":"claude","source":"oauth","error":{"message":"Claude Code credentials changed."}}]'
            exit 1
            ;;
          cli)
            echo '[{"provider":"claude","source":"claude","usage":{"updatedAt":"2026-12-06T20:00:00Z","primary":{"windowMinutes":300,"usedPercent":12},"secondary":{"windowMinutes":10080,"usedPercent":34}}}]'
            ;;
          *) exit 1 ;;
        esac
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)

        let snapshot = try await CodexBar(executable: cli).fetch(.claude)
        #expect(snapshot.shortTerm?.used == 12)
        #expect(snapshot.weekly?.used == 34)
    }

    @Test func retriesClaudeCodeWhenAnActiveSessionLacksAReset() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cli = directory.appending(path: "codexbar")
        try """
        #!/bin/sh
        case "$5" in
          oauth)
            echo '[{"provider":"claude","source":"oauth","error":{"message":"Claude Code credentials changed."}}]'
            exit 1
            ;;
          cli)
            if [ -f "$0.called" ]; then
              echo '[{"provider":"claude","source":"claude","usage":{"updatedAt":"2026-12-06T20:00:00Z","primary":{"windowMinutes":300,"usedPercent":12,"resetsAt":"2026-12-06T21:00:00Z"}}}]'
            else
              touch "$0.called"
              echo '[{"provider":"claude","source":"claude","usage":{"updatedAt":"2026-12-06T20:00:00Z","primary":{"windowMinutes":300,"usedPercent":12}}}]'
            fi
            ;;
          *) exit 1 ;;
        esac
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)

        let snapshot = try await CodexBar(executable: cli).fetch(.claude)
        #expect(snapshot.shortTerm?.reset == ISO8601DateFormatter().date(from: "2026-12-06T21:00:00Z"))
    }

    @Test func prefersClaudeWebOverCLIWhenOAuthCredentialsChange() async throws {
        let cli = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cli) }
        try """
        #!/bin/sh
        case "$5" in
          oauth)
            echo '[{"provider":"claude","source":"oauth","error":{"message":"Claude Code credentials changed."}}]'
            exit 1
            ;;
          web)
            echo '[{"provider":"claude","source":"web","usage":{"updatedAt":"2026-12-12T05:55:41Z","primary":{"windowMinutes":300,"usedPercent":36,"resetsAt":"2026-12-12T08:10:00Z"},"secondary":{"windowMinutes":10080,"usedPercent":14,"resetsAt":"2026-12-18T16:00:00Z"},"loginMethod":"Claude Pro"}}]'
            ;;
          cli)
            exit 99
            ;;
          *) exit 1 ;;
        esac
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)

        let snapshot = try await CodexBar(executable: cli).fetch(.claude)
        let iso = ISO8601DateFormatter()
        #expect(snapshot.shortTerm?.used == 36)
        #expect(snapshot.shortTerm?.reset == iso.date(from: "2026-12-12T08:10:00Z"))
        #expect(snapshot.weekly?.used == 14)
        #expect(snapshot.weekly?.reset == iso.date(from: "2026-12-18T16:00:00Z"))
        #expect(snapshot.plan == "Pro")
    }

    @Test func preservesWebAuthenticationIssueWhenCLIIsUnavailable() async throws {
        let cli = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cli) }
        try """
        #!/bin/sh
        case "$5" in
          oauth)
            echo '[{"provider":"claude","source":"oauth","error":{"message":"Claude OAuth credentials not found."}}]'
            exit 1
            ;;
          web)
            echo '[{"provider":"claude","source":"web","error":{"message":"Sign in to claude.ai."}}]'
            exit 1
            ;;
          cli)
            echo '[{"provider":"claude","source":"cli","error":{"message":"No available fetch strategy for claude."}}]'
            exit 1
            ;;
          *) exit 1 ;;
        esac
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)

        await #expect(throws: UsageIssue.authentication) {
            try await CodexBar(executable: cli).fetch(.claude)
        }
    }

    @Test func parsesClaudeCLIResetDescriptionsWhenResetsAtIsAbsent() throws {
        let iso = ISO8601DateFormatter()
        let cliPayload = Data("""
        [{"provider":"claude","source":"claude","usage":{
          "updatedAt":"2026-12-12T05:55:35Z",
          "dataConfidence":"percentOnly",
          "loginMethod":"Pro",
          "primary":{"usedPercent":36,"windowMinutes":300,"resetDescription":"Resets 2:10am (America/Chicago) · 2h 45m of 5h"},
          "secondary":{"usedPercent":13,"windowMinutes":10080,"resetDescription":"Resets Dec 18 at 10am (America/Chicago) · day 1 of 7"}
        }}]
        """.utf8)
        let snapshot = try CodexBar.parse(cliPayload, for: .claude)
        #expect(snapshot.shortTerm?.reset == iso.date(from: "2026-12-12T08:10:00Z"))
        #expect(snapshot.weekly?.reset == iso.date(from: "2026-12-18T16:00:00Z"))

        let rolloverPayload = Data("""
        [{"provider":"claude","source":"claude","usage":{
          "updatedAt":"2026-12-28T18:00:00Z",
          "primary":{"usedPercent":5,"windowMinutes":10080,"resetDescription":"Resets Jan 2 at 10am (America/Chicago)"}
        }}]
        """.utf8)
        let rollover = try CodexBar.parse(rolloverPayload, for: .claude)
        #expect(rollover.weekly?.reset == iso.date(from: "2027-01-02T16:00:00Z"))
    }

    @Test func acceptsGeminiAppAndRejectsCLISubstitution() throws {
        let window = """
        "primary":{"usedPercent":34,"windowMinutes":300}
        """
        let snapshot = try CodexBar.parse(payload(window, provider: .gemini, source: "Gemini app"), for: .gemini)
        #expect(snapshot.shortTerm?.used == 34)
        #expect(snapshot.confidence == .authoritative)
        #expect(throws: UsageIssue.invalidResponse) {
            try CodexBar.parse(payload(window, provider: .gemini, source: "Gemini CLI"), for: .gemini)
        }
    }

    @Test func parsesGoogleAIProAndUltraAndConfidence() throws {
        let pro = try CodexBar.parse(payload("""
        "primary":{"usedPercent":2,"windowMinutes":300,"resetsAt":"2026-12-09T06:37:40Z"},
        "secondary":{"usedPercent":1.580683,"windowMinutes":10080,"resetsAt":"2026-12-15T03:37:40Z"},
        "dataConfidence":"exact",
        "identity":{"loginMethod":"Google AI Pro"}
        """, provider: .gemini, source: "Gemini app"), for: .gemini)
        #expect(pro.plan == "Google AI Pro")
        #expect(pro.confidence == .authoritative)
        #expect(pro.shortTerm?.used == 2)
        #expect(pro.shortTerm?.percent(remaining: true) == 98)
        #expect(abs((pro.weekly?.used ?? 0) - 1.580683) < 0.0001)

        let estimated = try CodexBar.parse(payload("""
        "primary":{"usedPercent":10,"windowMinutes":300},
        "dataConfidence":"estimated",
        "loginMethod":"Google AI Ultra"
        """, provider: .gemini, source: "Gemini app"), for: .gemini)
        #expect(estimated.plan == "Google AI Ultra")
        #expect(estimated.confidence == .estimated)
    }

    @Test func detectsExpiredUsageWindowsAndLoadsLegacyCache() throws {
        let reset = Date(timeIntervalSince1970: 2_000)
        let window = UsageWindow(id: "primary", title: "5-hour", used: 27, minutes: 300, reset: reset)
        #expect(!window.isExpired(at: Date(timeIntervalSince1970: 1_999)))
        #expect(window.isExpired(at: Date(timeIntervalSince1970: 2_000)))
        #expect(window.isExpired(at: Date(timeIntervalSince1970: 2_500)))
        #expect(!UsageWindow(id: "p", title: "5-hour", used: 0, minutes: 300, reset: nil).isExpired(at: reset))

        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "legacy-usage-v1.json")
        try Data("""
        {"gemini":{"plan":"Pro","windows":[{"id":"primary","used":27,"title":"5-hour","reset":818401060,"minutes":300}],"updated":818396886}}
        """.utf8).write(to: url)
        let loaded = UsageCache(url: url).load()
        #expect(loaded[.gemini]?.plan == "Pro")
        #expect(loaded[.gemini]?.confidence == nil)
        #expect(loaded[.gemini]?.shortTerm?.used == 27)
    }

    @Test func discoversAndFetchesAnAdditionalProviderUsingItsConfiguredSource() async throws {
        let cli = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cli) }
        try """
        #!/bin/sh
        if [ "$1 $2" = 'config providers' ]; then
          echo '[{"provider":"cursor","displayName":"Cursor"},{"provider":"cursor","displayName":"Duplicate"},{"provider":"codex","displayName":"Codex"},{"provider":"both","displayName":"Both"},{"provider":"azureopenai","displayName":"Azure OpenAI"},{"provider":"doubao","displayName":"Doubao"}]'
        elif [ "$1 $2 $3 $4" = 'usage --provider cursor --json-only' ]; then
          echo '[{"provider":"cursor","source":"Cursor usage API","rateWindowLabels":{"primary":"Included requests"},"usage":{"updatedAt":"2026-12-06T20:00:00Z","primary":{"usedPercent":35,"windowMinutes":43200}}}]'
        else
          exit 1
        fi
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let backend = CodexBar(executable: cli)
        let providers = try await backend.listProviders()
        #expect(providers.map(\.name) == ["ChatGPT", "Cursor"])
        let cursor = try #require(providers.last?.id)
        let snapshot = try await backend.fetch(cursor)
        #expect(snapshot.windows.map(\.title) == ["Included requests"])
        #expect(snapshot.windows.first?.used == 35)
    }

    @Test(arguments: [
        ("HTTP 429: Too Many Requests", UsageIssue.rateLimited),
        ("No OAuth credentials found", UsageIssue.authentication),
        ("The network connection was lost", UsageIssue.offline),
        ("Request timed out", UsageIssue.timeout),
        ("Unable to parse provider response", UsageIssue.invalidResponse),
        ("Cannot read Chrome's profile. Check Files & Folders access.", UsageIssue.chromeProfileAccess),
        ("Google requires browser verification for Gemini usage. Open gemini.google.com/usage in your signed-in browser, then refresh.", UsageIssue.geminiBrowserVerification),
    ])
    func mapsErrorsToFixedMessages(message: String, issue: UsageIssue) {
        let raw = Data("""
        [{"provider":"claude","source":"oauth","error":{"code":1,"message":"\(message) private@example.invalid"}}]
        """.utf8)
        #expect(throws: issue) { try CodexBar.parse(raw, for: .claude) }
        #expect(!issue.detail(for: .claude).contains("private@example.invalid"))
    }

    @Test func invalidAndMissingData() {
        #expect(throws: UsageIssue.invalidResponse) {
            try CodexBar.parse(Data("unexpected".utf8), for: .codex)
        }
        #expect(throws: UsageIssue.unavailable) {
            try CodexBar.parse(payload(#""primary":{"usedPercent":-1}"#), for: .codex)
        }
        #expect(throws: UsageIssue.invalidResponse) {
            try CodexBar.parse(Data(#"[{"provider":"codex","source":"oauth"},{"provider":"codex","source":"oauth"}]"#.utf8), for: .codex)
        }
    }

    @Test func countdownIsLocalAndDoesNotInventAReset() {
        let now = Date(timeIntervalSince1970: 1_000)
        func countdown(_ offset: TimeInterval?) -> String {
            UsageWindow(id: "primary", title: "Session", used: 18,
                        minutes: 300, reset: offset.map(now.addingTimeInterval)).countdown(at: now)
        }
        #expect(countdown(nil) == "Reset time unavailable")
        #expect(UsageWindow(id: "primary", title: "5-hour", used: 0, minutes: 300, reset: nil).countdown(at: now) == "Starts when used")
        #expect(UsageWindow(id: "secondary", title: "Weekly", used: 0, minutes: 10_080, reset: nil).countdown(at: now) == "Starts when used")
        #expect(UsageWindow(id: "primary", title: "Monthly", used: 0, minutes: 43_200, reset: nil).countdown(at: now) == "Reset time unavailable")
        #expect(UsageWindow(id: "primary", title: "Session", used: 0, minutes: nil, reset: nil).countdown(at: now) == "Reset time unavailable")
        #expect(countdown(0) == "Reset due")
        #expect(countdown(-60) == "Reset due")
        #expect(countdown(1) == "Resets in 1m")
        #expect(countdown(3_661) == "Resets in 1h 2m")
        #expect(countdown(172_800) == "Resets in 2d 0h")
    }

    @Test func cacheRoundTripsAndRecoversFromCorruption() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "cache.json")
        let cache = UsageCache(url: url)
        #expect(cache.load().isEmpty)
        let snapshot = try CodexBar.parse(payload(#""primary":{"usedPercent":17,"windowMinutes":300}"#), for: .codex)
        try cache.save([.codex: snapshot])
        #expect(cache.load() == [.codex: snapshot])
        #expect(try !String(contentsOf: url, encoding: .utf8).contains("private@example.invalid"))
        try Data("damaged".utf8).write(to: url)
        #expect(cache.load().isEmpty)
        let cursor = try #require(Provider(rawValue: "cursor"))
        try cache.save([.claude: snapshot, cursor: snapshot])
        #expect(cache.load() == [.claude: snapshot, cursor: snapshot])
    }

    @Test func missingBackendExecutableIsActionable() async {
        let url = URL(fileURLWithPath: "/nonexistent/AIUsage/CodexBarCLI")
        await #expect(throws: UsageIssue.missingCLI) {
            try await CodexBar(executable: url).fetch(.codex)
        }
    }
}
