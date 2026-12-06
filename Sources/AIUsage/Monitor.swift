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
    private let backend: any UsageProviding
    private let cache: UsageCache
    private let settings: Preferences
    private var scheduler: Task<Void, Never>?
    private var inFlight: Set<Provider> = []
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
        for provider in Provider.allCases where settings.isEnabled(provider) && !inFlight.contains(provider) {
            if let until = backoff[provider]?.until, until > .now,
               !manual || readings[provider]?.issue == .rateLimited { continue }
            inFlight.insert(provider)
            var reading = readings[provider] ?? Reading()
            reading.pending = true
            readings[provider] = reading
            Task {
                do {
                    let snapshot = try await backend.fetch(provider)
                    backoff[provider] = nil
                    snapshots[provider] = snapshot
                    inFlight.remove(provider)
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
                    inFlight.remove(provider)
                    readings[provider] = Reading(snapshot: snapshots[provider], issue: issue, stale: snapshots[provider] != nil)
                }
            }
        }
    }
}
