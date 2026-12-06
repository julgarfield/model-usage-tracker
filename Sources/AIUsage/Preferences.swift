import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UsageCore

@MainActor
final class Preferences: ObservableObject {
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
    private let defaults = UserDefaults.standard
    @Published var interval = 5 { didSet { defaults.set(interval, forKey: "interval") } }
    @Published var remaining = false { didSet { defaults.set(remaining, forKey: "remaining") } }
    @Published var menuOnly = false { didSet { defaults.set(menuOnly, forKey: "menuOnly") } }
    @Published var floating = false { didSet { defaults.set(floating, forKey: "floating") } }
    @Published var appearance = Appearance.system { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    @Published private var disabled: Set<Provider> = []
    @Published private(set) var login = false
    @Published private(set) var loginMessage: String?

    init() {
        let savedInterval = defaults.integer(forKey: "interval")
        if Self.intervals.contains(savedInterval) { interval = savedInterval }
        remaining = defaults.bool(forKey: "remaining")
        menuOnly = defaults.bool(forKey: "menuOnly")
        floating = defaults.bool(forKey: "floating")
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        disabled = Set((defaults.stringArray(forKey: "disabled") ?? []).compactMap(Provider.init(rawValue:)))
        syncLogin()
    }

    func isEnabled(_ provider: Provider) -> Bool { !disabled.contains(provider) }

    func setEnabled(_ provider: Provider, enabled: Bool) {
        if enabled { disabled.remove(provider) } else { disabled.insert(provider) }
        defaults.set(disabled.map(\.rawValue), forKey: "disabled")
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
