import Foundation
import Testing
@testable import UsageCore

/// Antigravity's quota is its own allowance, read from `agy usage --json`;
/// the Gemini app's stays with CodexBar. Nothing is guessed.
struct AntigravityTests {
    let sample = Data("""
    Loading…
    {"conversation_id":"x","status":"SUCCESS","response":"","duration_seconds":0,"num_turns":0,
     "usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},
     "command":{"name":"usage","data":{"description":"","groups":[
       {"name":"Gemini Models","description":"","buckets":[
         {"id":"gemini-weekly","name":"Weekly","description":"","window":"weekly","remaining_fraction":0.923,"reset_time":"2026-12-12T00:00:00Z"},
         {"id":"gemini-5h","name":"5 hours","description":"","window":"5h","remaining_fraction":1,"reset_time":"2026-12-08T15:00:00.5Z"}]},
       {"name":"Other Models","description":"","buckets":[{"id":"o","name":"o","description":"","window":"5h","remaining_fraction":0.1,"reset_time":"2026-12-08T15:00:00Z"}]}]}}}
    """.utf8)

    @Test func parsesTheGeminiModelsGroupOnly() throws {
        let s = try AntigravityCLI.parse(sample)
        #expect(s.windows.count == 2)
        #expect(abs((s.weekly?.used ?? 0) - 7.7) < 0.01)
        #expect(s.shortTerm?.used == 0 && s.shortTerm?.minutes == 300)
        #expect(s.weekly?.reset != nil && s.shortTerm?.reset != nil)
        #expect(s.plan == nil)   // not reported, not guessed
        #expect(s.confidence == .authoritative)
    }

    @Test func preservesMultipleModelSpecificGeminiGroups() throws {
        let multi = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Pro","buckets":[{"id":"pro-5h","window":"5h","remaining_fraction":0.75}]},
          {"name":"Gemini Flash","buckets":[{"id":"flash-5h","window":"5h","remaining_fraction":0.95},{"id":"flash-daily","name":"Daily","window":"24h","remaining_fraction":0.8}]}
        ]}}}
        """.utf8)
        let s = try AntigravityCLI.parse(multi)
        #expect(s.windows.map(\.title) == ["Gemini Pro · 5-hour", "Gemini Flash · 5-hour", "Gemini Flash · Daily"])
        #expect(s.windows[0].used == 25)
        #expect(abs(s.windows[1].used - 5) < 0.001)
        #expect(abs(s.windows[2].used - 20) < 0.001)
        #expect(s.windows[2].minutes == 1440)
    }

    @Test func classifiesStderrErrorsAndPassesNonInteractiveEnv() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appending(path: "agy")
        try """
        #!/bin/sh
        if [ "$AGY_CLI_DISABLE_AUTO_UPDATE" != "true" ] || [ "$BROWSER" != "/usr/bin/false" ]; then
          echo "missing non-interactive env" >&2
          exit 2
        fi
        case "$MODE" in
          auth) echo "Error: Please sign in to view account usage." >&2; exit 1 ;;
          offline) echo "Error: dial tcp 127.0.0.1:1: connect: connection refused" >&2; exit 1 ;;
          rate) echo "Error: 429 resource_exhausted" >&2; exit 1 ;;
        esac
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

        #expect(AntigravityCLI.issue(fromStderr: Data("Error: Please sign in to view account usage.\n".utf8)) == .authentication)
        #expect(AntigravityCLI.issue(fromStderr: Data("dial tcp: connection refused\n".utf8)) == .offline)
        #expect(AntigravityCLI.issue(fromStderr: Data("429 resource_exhausted\n".utf8)) == .rateLimited)

        // Verify the fetch pipeline classifies stderr on exit != 0 instead of returning invalidResponse
        let authFail = dir.appending(path: "agy-auth")
        try """
        #!/bin/sh
        echo "Error: Please sign in to view account usage." >&2
        exit 1
        """.write(to: authFail, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: authFail.path)
        await #expect(throws: UsageIssue.authentication) {
            try await AntigravityCLI(executable: authFail).fetch(.antigravity)
        }

        let netFail = dir.appending(path: "agy-net")
        try """
        #!/bin/sh
        echo "Error: Post https://daily-cloudcode-pa.googleapis.com: dial tcp 127.0.0.1:1: connect: connection refused" >&2
        exit 1
        """.write(to: netFail, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: netFail.path)
        await #expect(throws: UsageIssue.offline) {
            try await AntigravityCLI(executable: netFail).fetch(.antigravity)
        }

        // Verify the fetch pipeline launches with AGY_CLI_DISABLE_AUTO_UPDATE=true and BROWSER=/usr/bin/false
        let checkEnv = dir.appending(path: "agy-env")
        try """
        #!/bin/sh
        if [ "$AGY_CLI_DISABLE_AUTO_UPDATE" != "true" ] || [ "$BROWSER" != "/usr/bin/false" ]; then
          exit 1
        fi
        echo '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g-5h","window":"5h","remaining_fraction":0.9}]}]}}}'
        """.write(to: checkEnv, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: checkEnv.path)
        let snap = try await AntigravityCLI(executable: checkEnv).fetch(.antigravity)
        #expect(abs((snap.shortTerm?.used ?? 0) - 10) < 0.001)
    }

    @Test func failuresAreNotTurnedIntoNumbers() {
        #expect(throws: UsageIssue.authentication) { try AntigravityCLI.parse(Data(#"{"status":"UNAUTHENTICATED"}"#.utf8)) }
        #expect(throws: UsageIssue.invalidResponse) { try AntigravityCLI.parse(Data("not json".utf8)) }
        #expect(throws: UsageIssue.unavailable) { try AntigravityCLI.parse(Data(#"{"status":"SUCCESS","command":{"data":{"groups":[]}}}"#.utf8)) }
    }

    struct Fixed: UsageProviding {
        let label: String
        func fetch(_ provider: Provider) async throws -> UsageSnapshot {
            UsageSnapshot(windows: [UsageWindow(id: label, title: label, used: 1, minutes: nil, reset: nil)], updated: .now)
        }
    }

    @Test func providersGoToTheirOwnSource() async throws {
        let routed = RoutedUsage(codexBar: Fixed(label: "codexbar"), antigravity: Fixed(label: "agy"))
        #expect(try await routed.fetch(.antigravity).windows.first?.id == "agy")
        #expect(try await routed.fetch(.gemini).windows.first?.id == "codexbar")
        #expect(Provider.gemini.scope != Provider.antigravity.scope)
    }

    @Test func statusRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aiusage-status-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = UsageStatus(writer: .init(pid: 1, version: "t", interval: 60, lastAttempt: Date(timeIntervalSince1970: 100)),
                            providers: ["gemini": .init(state: "stale", issue: "authentication", lastSuccess: Date(timeIntervalSince1970: 50), nextAttempt: nil, source: "Gemini app", confidence: "stale")])
        try s.save(to: url)
        #expect(UsageStatus.load(from: url) == s)

        let legacyURL = FileManager.default.temporaryDirectory.appendingPathComponent("aiusage-legacy-status-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: legacyURL) }
        try Data("""
        {"providers":{"gemini":{"state":"fresh","lastSuccess":50}},"writer":{"pid":1,"version":"1.0","interval":5,"lastAttempt":100}}
        """.utf8).write(to: legacyURL)
        let legacy = UsageStatus.load(from: legacyURL)
        #expect(legacy?.providers["gemini"]?.state == "fresh")
        #expect(legacy?.providers["gemini"]?.source == nil)
    }
}

/// Opt-in: AIUSAGE_AGY_SAMPLE=<file with real `agy usage --json` output>.
struct AntigravityLiveSampleTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AIUSAGE_AGY_SAMPLE"] != nil))
    func parsesARealReport() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: ProcessInfo.processInfo.environment["AIUSAGE_AGY_SAMPLE"]!))
        let s = try AntigravityCLI.parse(data)
        #expect(!s.windows.isEmpty)
        print("live sample windows:", s.windows.map { "\($0.title) \(Int($0.used))% used" })
    }
}
