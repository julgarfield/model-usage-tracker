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
        let s = UsageStatus(writer: .init(pid: 1, version: "t", interval: 60, lastAttempt: Date(timeIntervalSince1970: 100)),
                            providers: ["gemini": .init(state: "stale", issue: "authentication", lastSuccess: Date(timeIntervalSince1970: 50), nextAttempt: nil)])
        try s.save(to: url)
        #expect(UsageStatus.load(from: url) == s)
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
