import AppKit
import Combine
import SwiftUI

@main
struct AIUsageApp: App {
    @NSApplicationDelegateAdaptor(AppController.self) private var controller

    var body: some Scene {
        MenuBarExtra("AI Usage", systemImage: "chart.pie") {
            Dashboard(settings: controller.settings, monitor: controller.monitor, compact: true) {
                controller.showDashboard()
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(settings: controller.settings, monitor: controller.monitor)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Show Dashboard", action: controller.showDashboard)
                    .keyboardShortcut("1")
            }
            CommandGroup(after: .sidebar) {
                Button("Refresh Usage") { controller.monitor.refresh() }
                    .keyboardShortcut("r")
            }
        }
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    let settings = Preferences()
    lazy var monitor = Monitor(settings: settings)
    private var window: NSWindow?
    private var subscriptions: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(settings.menuOnly ? .accessory : .regular)
        NSApp.appearance = settings.appearance.native
        settings.$menuOnly.dropFirst().sink { menuOnly in
            NSApp.setActivationPolicy(menuOnly ? .accessory : .regular)
        }.store(in: &subscriptions)
        settings.$appearance.dropFirst().sink { NSApp.appearance = $0.native }.store(in: &subscriptions)
        settings.$floating.dropFirst().sink { [weak self] floating in
            self?.window?.level = floating ? .floating : .normal
        }.store(in: &subscriptions)
        settings.$interval.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.monitor.reschedule() }
        }.store(in: &subscriptions)

        monitor.start()
        if !settings.menuOnly { showDashboard() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDashboard()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.absoluteString == "aiusage://refresh" }) else { return }
        monitor.refresh()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func showDashboard() {
        if window == nil {
            let dashboard = Dashboard(settings: settings, monitor: monitor, compact: false, showDashboard: {})
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 565),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            created.title = "AI Usage"
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.isReleasedWhenClosed = false
            let hostingController = NSHostingController(rootView: dashboard)
            hostingController.sizingOptions = []
            created.contentViewController = hostingController
            created.contentMinSize = NSSize(width: 320, height: 360)
            created.setContentSize(NSSize(width: 780, height: 565))
            created.level = settings.floating ? .floating : .normal
            created.center()
            created.setFrameAutosaveName("AI Usage Dashboard")
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
