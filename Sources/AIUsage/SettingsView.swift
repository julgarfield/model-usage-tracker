import AppKit
import SwiftUI
import UsageCore

struct SettingsView: View {
    @ObservedObject var settings: Preferences
    @ObservedObject var monitor: Monitor

    var body: some View {
        TabView {
            Form {
                Picker("Refresh every", selection: $settings.interval) {
                    ForEach(Preferences.intervals, id: \.self) { Text("\($0) min").tag($0) }
                }
                Picker("Show percentage", selection: $settings.remaining) {
                    Text("Used").tag(false)
                    Text("Remaining").tag(true)
                }
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(Preferences.Appearance.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Launch at login", isOn: Binding(get: { settings.login }, set: settings.setLogin))
                if let message = settings.loginMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Menu bar only", isOn: $settings.menuOnly)
                Toggle("Keep dashboard above other windows", isOn: $settings.floating)
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                if CodexBar.locate() == nil {
                    Section {
                        Link("Get CodexBar", destination: CodexBar.releasePage)
                        Text("Run make setup in the project folder, or install the CodexBar app.").font(.caption)
                    }
                }
                ForEach(Provider.allCases) { provider in
                    Section(provider.name) {
                        Toggle("Monitor usage", isOn: Binding(
                            get: { settings.isEnabled(provider) },
                            set: { enabled in
                                settings.setEnabled(provider, enabled: enabled)
                                if enabled { monitor.refresh() }
                            }
                        ))
                        if settings.isEnabled(provider) {
                            Text(connection(for: provider)).font(.caption.weight(.medium))
                            Text(monitor.readings[provider]?.issue?.detail(for: provider) ?? provider.setup)
                                .font(.caption).foregroundStyle(.secondary)
                            if provider == .gemini, monitor.readings[provider]?.issue == .chromeProfileAccess {
                                Button("Choose Chrome Folder…", action: chooseChromeFolder)
                            }
                        }
                        Link("Open usage page", destination: provider.accountPage)
                    }
                }
                Button("Refresh Connections") { monitor.refresh() }
                    .disabled(monitor.isRefreshing)
            }
            .formStyle(.grouped)
            .tabItem { Label("Providers", systemImage: "person.crop.circle") }
        }
        .frame(width: 505, height: 440)
        .onAppear { settings.syncLogin() }
    }

    private func connection(for provider: Provider) -> String {
        guard let reading = monitor.readings[provider] else { return "Waiting for usage" }
        if let issue = reading.issue { return issue.title }
        if reading.pending { return "Checking connection…" }
        if reading.stale { return "Cached usage" }
        return reading.snapshot == nil ? "Usage unavailable" : "Connected"
    }

    private func chooseChromeFolder() {
        let chrome = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)
        let panel = NSOpenPanel()
        panel.directoryURL = chrome
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.message = "Choose the Chrome folder to let AI Usage read the selected Gemini account’s session."
        panel.prompt = "Grant Access"
        if panel.runModal() == .OK, panel.url?.standardizedFileURL.path == chrome.standardizedFileURL.path {
            monitor.refresh()
        }
    }
}
