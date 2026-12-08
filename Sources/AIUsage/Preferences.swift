import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UsageCore

@MainActor
final class Preferences: ObservableObject {
    struct Placement: Codable, Identifiable {
        let option: ProviderOption
        var dashboard = true
        var menuBar = true
        var cardWidth: CardWidth?
        var cardDetail: CardDetail?

        var id: Provider { option.id }
        var isVisible: Bool { dashboard || menuBar }
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case system = "System", light = "Light", dark = "Dark"
        var id: Self { self }
        var native: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    static let intervals = [1, 2, 5, 10, 15, 30, 60]
    static let columnChoices = [0, 1, 2, 3, 4]
    private let defaults = UserDefaults.standard
    @Published var interval = 5 { didSet { defaults.set(interval, forKey: "interval") } }
    @Published var remaining = false { didSet { defaults.set(remaining, forKey: "remaining") } }
    @Published var menuOnly = false { didSet { defaults.set(menuOnly, forKey: "menuOnly") } }
    @Published var floating = false { didSet { defaults.set(floating, forKey: "floating") } }
    @Published var appearance = Appearance.system { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    @Published var dashboardColumns = 0 { didSet { defaults.set(dashboardColumns, forKey: "dashboardColumns") } }
    @Published var tightSpacing = false { didSet { defaults.set(tightSpacing, forKey: "dashboardTightSpacing") } }
    @Published private(set) var providers: [Placement] = [] {
        didSet { defaults.set(try? JSONEncoder().encode(providers), forKey: "providerPlacements") }
    }
    @Published private(set) var login = false
    @Published private(set) var loginMessage: String?

    init() {
        let savedInterval = defaults.integer(forKey: "interval")
        if Self.intervals.contains(savedInterval) { interval = savedInterval }
        remaining = defaults.bool(forKey: "remaining")
        menuOnly = defaults.bool(forKey: "menuOnly")
        floating = defaults.bool(forKey: "floating")
        let columns = defaults.integer(forKey: "dashboardColumns")
        if Self.columnChoices.contains(columns) { dashboardColumns = columns }
        tightSpacing = defaults.bool(forKey: "dashboardTightSpacing")
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        if let data = defaults.data(forKey: "providerPlacements"),
           let placements = try? JSONDecoder().decode([Placement].self, from: data) {
            providers = Self.addingNewBuiltIns(to: placements, defaults: defaults)
        } else {
            let disabled = Set(defaults.stringArray(forKey: "disabled") ?? [])
            providers = ProviderOption.builtIns.map { option in
                // Antigravity only where its CLI is installed.
                let visible = !disabled.contains(option.id.rawValue) && (option.id != .antigravity || AntigravityCLI.locate() != nil)
                return Placement(option: option, dashboard: visible, menuBar: visible)
            }
        }
        syncLogin()
    }

    /// Built-in providers added after a setup was saved (Antigravity) are
    /// added once, so existing setups get them without a trip to Settings;
    /// one the user removes later isn't added back.
    static func addingNewBuiltIns(to placements: [Placement], defaults: UserDefaults,
                                  antigravityInstalled: () -> Bool = { AntigravityCLI.locate() != nil }) -> [Placement] {
        var offered = Set(defaults.stringArray(forKey: "offeredBuiltIns") ?? [])
        var result = placements
        for option in ProviderOption.builtIns where !offered.contains(option.id.rawValue) {
            offered.insert(option.id.rawValue)
            guard !result.contains(where: { $0.id == option.id }) else { continue }
            let visible = option.id != .antigravity || antigravityInstalled()
            result.append(Placement(option: option, dashboard: visible, menuBar: visible))
        }
        defaults.set(offered.sorted(), forKey: "offeredBuiltIns")
        return result
    }

    func isEnabled(_ provider: Provider) -> Bool {
        providers.contains { $0.id == provider && $0.isVisible }
    }

    func add(_ option: ProviderOption) {
        guard !providers.contains(where: { $0.id == option.id }) else { return }
        providers.append(Placement(option: option))
    }

    func remove(_ provider: Provider) {
        providers.removeAll { $0.id == provider }
    }

    func setPlacement<Value>(_ provider: Provider, at keyPath: WritableKeyPath<Placement, Value>, to value: Value) {
        guard let index = providers.firstIndex(where: { $0.id == provider }) else { return }
        providers[index][keyPath: keyPath] = value
    }

    func moveProvider(_ provider: Provider, by offset: Int) {
        guard let index = providers.firstIndex(where: { $0.id == provider }),
              providers.indices.contains(index + offset) else { return }
        providers.swapAt(index, index + offset)
    }

    func resetLayout() {
        dashboardColumns = 0
        tightSpacing = false
        providers = providers.map { placement in
            var placement = placement
            placement.cardWidth = nil
            placement.cardDetail = nil
            return placement
        }
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            syncLogin()
        } catch {
            syncLogin()
            loginMessage = "macOS couldn’t change this setting. Launch the installed app from Applications."
        }
    }

    func syncLogin() {
        let status = SMAppService.mainApp.status
        login = status == .enabled || status == .requiresApproval
        loginMessage = status == .requiresApproval ? "Allow AI Usage under Login Items in System Settings." : nil
    }
}
