import AppKit
import SwiftUI
import UsageCore

struct SettingsView: View {
    @ObservedObject var settings: Preferences
    @ObservedObject var monitor: Monitor
    @State private var addingProvider = false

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
                Section {
                    Button("Add Provider…", systemImage: "plus") { addingProvider = true }
                    Button("Refresh Connections") { monitor.refresh() }
                        .disabled(monitor.isRefreshing || !settings.providers.contains(where: \.isVisible))
                }
                ForEach(settings.providers, content: providerSection)
            }
            .formStyle(.grouped)
            .tabItem { Label("Providers", systemImage: "person.crop.circle") }

            Form {
                Section {
                    Picker("Dashboard columns", selection: $settings.dashboardColumns) {
                        ForEach(Preferences.columnChoices, id: \.self) { columns in
                            Text(columns == 0 ? "Automatic" : "\(columns)").tag(columns)
                        }
                    }
                    Toggle("Tight spacing", isOn: $settings.tightSpacing)
                    Button("Reset Card Layout", action: settings.resetLayout)
                } footer: {
                    Text("Narrow windows use fewer columns. Wide cards use two columns when space allows.")
                }
                ForEach(settings.providers, content: layoutSection)
            }
            .formStyle(.grouped)
            .tabItem { Label("Layout", systemImage: "rectangle.3.group") }
        }
        .frame(width: 505, height: 440)
        .sheet(isPresented: $addingProvider) {
            AddProviderView(excluding: Set(settings.providers.map(\.id))) { option in
                settings.add(option)
                monitor.refresh(option.id)
            }
        }
        .onAppear { settings.syncLogin() }
    }

    private func layoutSection(_ placement: Preferences.Placement) -> some View {
        Section(placement.option.name) {
            Toggle("Show on dashboard", isOn: visibility(of: placement, at: \.dashboard))
            Picker("Card width", selection: Binding {
                placement.cardWidth ?? .standard
            } set: { width in
                settings.setPlacement(placement.id, at: \.cardWidth, to: width)
            }) {
                ForEach(CardWidth.allCases, id: \.self) { width in Text(width.rawValue).tag(width) }
            }
            Picker("Card detail", selection: Binding {
                placement.cardDetail ?? .detailed
            } set: { detail in
                settings.setPlacement(placement.id, at: \.cardDetail, to: detail)
            }) {
                ForEach(CardDetail.allCases, id: \.self) { detail in Text(detail.rawValue).tag(detail) }
            }
            HStack {
                Button("Move Up", systemImage: "arrow.up") { settings.moveProvider(placement.id, by: -1) }
                    .disabled(settings.providers.first?.id == placement.id)
                    .accessibilityLabel("Move \(placement.option.name) up")
                Button("Move Down", systemImage: "arrow.down") { settings.moveProvider(placement.id, by: 1) }
                    .disabled(settings.providers.last?.id == placement.id)
                    .accessibilityLabel("Move \(placement.option.name) down")
            }
            .buttonStyle(.borderless)
        }
    }

    private func providerSection(_ placement: Preferences.Placement) -> some View {
        let provider = placement.id
        return Section(placement.option.name) {
            Toggle("Show on dashboard", isOn: visibility(of: placement, at: \.dashboard))
            Toggle("Show in menu bar", isOn: visibility(of: placement, at: \.menuBar))
            if placement.isVisible {
                Text(connection(for: provider)).font(.caption.weight(.medium))
                if let issue = monitor.readings[provider]?.issue {
                    Text(issue.detail(for: provider)).font(.caption).foregroundStyle(.secondary)
                    if provider == .gemini, issue == .chromeProfileAccess {
                        Button("Choose Chrome Folder…", action: chooseChromeFolder)
                    }
                } else if monitor.readings[provider]?.snapshot == nil {
                    Text(provider.setup).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let page = provider.accountPage {
                Link("Open usage page", destination: page)
            } else {
                Link("Provider setup guide", destination: CodexBar.providerGuide)
            }
            if provider == .codex {
                Link("Get the Codex app", destination: URL(string: "https://developers.openai.com/codex/app")!)
            }
            Button("Remove \(placement.option.name)", role: .destructive) { settings.remove(provider) }
        }
    }

    private func visibility(of placement: Preferences.Placement, at surface: WritableKeyPath<Preferences.Placement, Bool>) -> Binding<Bool> {
        Binding {
            placement[keyPath: surface]
        } set: { visible in
            settings.setPlacement(placement.id, at: surface, to: visible)
            if visible && !placement.isVisible { monitor.refresh(placement.id) }
        }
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

private struct AddProviderView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var catalog: [ProviderOption] = ProviderOption.builtIns
    @State private var loading = true
    @State private var issue: UsageIssue?
    let excluding: Set<Provider>
    let add: (ProviderOption) -> Void

    private var results: [ProviderOption] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.filter { option in
            !excluding.contains(option.id) && (text.isEmpty || option.name.localizedCaseInsensitiveContains(text)
                || option.id.rawValue.localizedCaseInsensitiveContains(text))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a provider").font(.title2.bold())
            TextField("Search providers", text: $query)
            if loading {
                ProgressView("Loading providers…").controlSize(.small)
            } else if let issue {
                Text("Couldn’t load more providers. \(issue.detail(for: .codex))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            List {
                if results.isEmpty && !loading {
                    Text("No matching providers").foregroundStyle(.secondary)
                }
                ForEach(results) { option in
                    HStack {
                        Text(option.name)
                        Spacer()
                        Button("Add") {
                            add(option)
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Add \(option.name)")
                    }
                }
            }
            HStack {
                Link("Provider setup guide", destination: CodexBar.providerGuide)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(width: 440, height: 375)
        .task {
            // Built-ins first (Antigravity isn't a CodexBar provider), then CodexBar's.
            do {
                let listed = try await CodexBar().listProviders()
                catalog = ProviderOption.builtIns + listed.filter { o in !ProviderOption.builtIns.contains { $0.id == o.id } }
            }
            catch { issue = error as? UsageIssue ?? .invalidResponse }
            loading = false
        }
    }
}
