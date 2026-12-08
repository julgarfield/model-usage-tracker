import Combine
import Foundation
import UsageCore

@MainActor
final class Monitor: ObservableObject {
    struct Reading {
        var snapshot: UsageSnapshot?
        var issue: UsageIssue?
        var stale = false
        var pending = false
    }

    @Published private(set) var readings: [Provider: Reading] = [:]
    @Published private(set) var cacheWarning = false
    @Published private(set) var isReconnectingGemini = false
    private let backend: any UsageProviding
    private let cache: UsageCache
    private let settings: Preferences
    private var scheduler: Task<Void, Never>?
    private var inFlight: [Provider: Task<Void, Never>] = [:]
    private var backoff: [Provider: (count: Int, until: Date)] = [:]
    private var snapshots: [Provider: UsageSnapshot]

    init(settings: Preferences, backend: any UsageProviding = CodexBar()) {
        self.settings = settings
        self.backend = backend
        let directory = URL.applicationSupportDirectory.appending(path: "AI Usage", directoryHint: .isDirectory)
        let cache = UsageCache(url: directory.appending(path: "usage-v1.json"))
        self.cache = cache
        snapshots = cache.load()
        readings = snapshots.mapValues { Reading(snapshot: $0, stale: true) }
    }

    var lastUpdate: Date? {
        readings.filter { settings.isEnabled($0.key) }.values.compactMap { $0.snapshot?.updated }.max()
    }

    var isRefreshing: Bool { !inFlight.isEmpty }

    func start() {
        reschedule()
        refresh()
    }

    func reschedule() {
        scheduler?.cancel()
        scheduler = Task { [weak self, minutes = settings.interval] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(minutes * 60), tolerance: .seconds(5)) }
                catch { return }
                self?.refresh(manual: false)
            }
        }
    }

    func refresh(manual: Bool = true) {
        for provider in Provider.allCases {
            refresh(provider, manual: manual)
        }
    }

    func retryGeminiAfterOpeningUsagePage(onSuccess: @escaping () -> Void) {
        guard !isReconnectingGemini, settings.isEnabled(.gemini) else { return }
        isReconnectingGemini = true
        let previousUpdate = readings[.gemini]?.snapshot?.updated
        Task {
            defer { isReconnectingGemini = false }
            // Give the usage page time to load and allow time for any Google prompt.
            for delay in [4, 16, 40] {
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
                guard settings.isEnabled(.gemini) else { return }
                if let updated = readings[.gemini]?.snapshot?.updated,
                   readings[.gemini]?.stale == false,
                   previousUpdate.map({ updated > $0 }) ?? true {
                    onSuccess()
                    return
                }
                guard let attempt = refresh(.gemini, manual: true) else { return }
                await attempt.value
                guard settings.isEnabled(.gemini) else { return }
                if readings[.gemini]?.stale == false, readings[.gemini]?.snapshot != nil {
                    onSuccess()
                    return
                }
                guard let issue = readings[.gemini]?.issue,
                      issue == .authentication || issue == .geminiBrowserVerification else { return }
            }
        }
    }

    @discardableResult
    private func refresh(_ provider: Provider, manual: Bool) -> Task<Void, Never>? {
        guard settings.isEnabled(provider) else { return nil }
        if let existing = inFlight[provider] { return existing }
        if let until = backoff[provider]?.until, until > .now,
           !manual || readings[provider]?.issue == .rateLimited { return nil }

        var reading = readings[provider] ?? Reading()
        reading.pending = true
        readings[provider] = reading
        let task = Task {
            defer { inFlight[provider] = nil }
            do {
                let snapshot = try await backend.fetch(provider)
                backoff[provider] = nil
                snapshots[provider] = snapshot
                readings[provider] = Reading(snapshot: snapshot)
                do {
                    try cache.save(snapshots)
                    cacheWarning = false
                } catch { cacheWarning = true }
            } catch {
                let issue = error as? UsageIssue ?? .invalidResponse
                let count = min(5, (backoff[provider]?.count ?? 0) + 1)
                let minimum = issue == .rateLimited ? 300 : 60
                let delay = min(3600, max(minimum, settings.interval * 60) * (1 << (count - 1)))
                backoff[provider] = (count, Date.now.addingTimeInterval(Double(delay)))
                readings[provider] = Reading(snapshot: snapshots[provider], issue: issue, stale: snapshots[provider] != nil)
            }
        }
        inFlight[provider] = task
        return task
    }
}
