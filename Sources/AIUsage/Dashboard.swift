import AppKit
import SwiftUI
import UsageCore

struct Dashboard: View {
    @State private var geminiPageFailedToOpen = false
    @ObservedObject var settings: Preferences
    @ObservedObject var monitor: Monitor
    let compact: Bool
    let showDashboard: () -> Void

    private var visibleProviders: [Preferences.Placement] {
        settings.providers.filter { compact ? $0.menuBar : $0.dashboard }
    }

    var body: some View {
        if compact {
            dashboard(width: 525)
                .frame(width: 525, height: 400)
        } else {
            GeometryReader { geometry in
                dashboard(width: geometry.size.width)
            }
        }
    }

    private func dashboard(width: CGFloat) -> some View {
        let narrow = !compact && width < 665
        let horizontalPadding: CGFloat = compact ? 14 : (narrow ? 16 : 30)
        let tight = !compact && settings.tightSpacing
        let gap: CGFloat = compact || tight ? 10 : 18
        let providers = visibleProviders
        let available = max(1, width - horizontalPadding * 2)
        let capacity = max(1, Int((available + gap) / ((compact ? 145 : 185) + gap)))
        let requested = compact ? 3 : settings.dashboardColumns
        let automatic = narrow ? 1 : min(4, max(1, providers.count))
        let columns = min(capacity, requested == 0 ? automatic : requested)
        let widths = providers.map { compact ? CardWidth.standard : ($0.cardWidth ?? .standard) }
        let rows = DashboardLayout.rows(widths: widths, columns: columns)
        let columnWidth = (available - gap * CGFloat(columns - 1)) / CGFloat(columns)

        return VStack(spacing: 0) {
            header(stacked: narrow)
            Divider()
            if providers.isEmpty {
                ContentUnavailableView {
                    Label("No providers shown", systemImage: "chart.pie")
                } description: {
                    Text("Choose which providers to show in Settings → Providers.")
                } actions: {
                    SettingsLink { Text("Open Settings") }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        LazyVStack(alignment: .leading, spacing: gap) {
                            ForEach(rows, id: \.self) { row in
                                HStack(alignment: .top, spacing: gap) {
                                    ForEach(row, id: \.self) { index in
                                        let placement = providers[index]
                                        let span = widths[index].span(in: columns)
                                        let cardWidth = columnWidth * CGFloat(span) + gap * CGFloat(span - 1)
                                        ProviderCard(
                                            option: placement.option, reading: monitor.readings[placement.id],
                                            remaining: settings.remaining, compact: compact || tight,
                                            stacked: !compact && (columns == 1 || span > 1),
                                            summary: !compact && placement.cardDetail == .summary,
                                            now: timeline.date, reconnectGemini: reconnectGemini,
                                            reconnectingGemini: monitor.isReconnectingGemini
                                        )
                                        .padding(compact || tight ? 8 : 13)
                                        .frame(width: cardWidth)
                                        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 13))
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, compact || tight || narrow ? 12 : 20)
                    }
                }
            }
            Divider()
            footer(stacked: narrow)
        }
        .background(.background)
        .alert("Couldn’t open Gemini", isPresented: $geminiPageFailedToOpen) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Open Gemini’s usage page in your signed-in browser, then refresh AI Usage.")
        }
    }

    private func reconnectGemini() {
        guard let tab = GeminiUsageTab.open() else {
            geminiPageFailedToOpen = true
            return
        }
        monitor.retryGeminiAfterOpeningUsagePage(onSuccess: tab.close)
    }

    private func header(stacked: Bool) -> some View {
        HStack(alignment: .center, spacing: 13) {
            VStack(alignment: .leading, spacing: 3) {
                Text("AI Usage").font(compact || stacked ? .title2.bold() : .largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(settings.remaining ? "Percentage remaining" : "Percentage used")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if monitor.isRefreshing {
                ProgressView().controlSize(.small).accessibilityLabel("Refreshing usage")
            }
            Button {
                monitor.refresh()
            } label: {
                if compact || stacked {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon)
                }
            }
            .disabled(monitor.isRefreshing || !settings.providers.contains(where: \.isVisible))
            .help("Refresh usage (⌘R)")
            SettingsLink {
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
            }
            .help("Settings (⌘,)")
        }
        .controlSize(compact || stacked ? .regular : .large)
        .padding(.horizontal, compact || stacked ? 17 : 30)
        .padding(.top, compact ? 15 : 37)
        .padding(.bottom, compact || stacked ? 13 : 20)
    }

    private func footer(stacked: Bool) -> some View {
        let hasStaleOrFailing = visibleProviders.contains {
            let reading = monitor.readings[$0.id]
            return reading?.stale == true || reading?.issue != nil
        }
        return HStack(spacing: 7) {
            Image(systemName: hasStaleOrFailing ? "exclamationmark.triangle" : "clock").accessibilityHidden(true)
            if let updated = visibleProviders.compactMap({ monitor.readings[$0.id]?.snapshot?.updated }).max() {
                let suffix = hasStaleOrFailing ? " · some readings stale" : ""
                Text("Last updated \(updated.formatted(.dateTime.month(.abbreviated).day().hour().minute()))\(suffix)")
            } else {
                Text(hasStaleOrFailing ? "No successful update yet · refresh failing" : "No successful update yet")
            }
            if monitor.cacheWarning {
                Image(systemName: "exclamationmark.triangle").help("Couldn’t save usage to the local cache.")
                    .accessibilityLabel("Couldn’t save usage to the local cache")
            }
            Spacer()
            if compact {
                Button("Open Dashboard", action: showDashboard)
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, compact || stacked ? 17 : 30)
        .padding(.vertical, compact || stacked ? 10 : 13)
    }
}

private struct ProviderCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let option: ProviderOption
    let reading: Monitor.Reading?
    let remaining: Bool
    let compact: Bool
    let stacked: Bool
    let summary: Bool
    let now: Date
    let reconnectGemini: () -> Void
    let reconnectingGemini: Bool

    private var small: Bool { compact || stacked || summary }
    private var provider: Provider { option.id }
    private var snapshot: UsageSnapshot? { reading?.snapshot }
    private var hasSubscriptionLayout: Bool { Provider.builtIns.contains(provider) }
    private var inner: UsageWindow? { hasSubscriptionLayout ? snapshot?.shortTerm : snapshot?.windows.first }
    private var outer: UsageWindow? {
        hasSubscriptionLayout ? snapshot?.weekly : snapshot?.windows.dropFirst().first
    }

    private var accent: Color {
        switch provider {
        case .codex: Color(red: 16 / 255, green: 163 / 255, blue: 127 / 255)
        case .claude: Color(red: 217 / 255, green: 119 / 255, blue: 87 / 255)
        case .gemini: Color(red: 66 / 255, green: 133 / 255, blue: 244 / 255)
        case .antigravity: Color(red: 51 / 255, green: 103 / 255, blue: 214 / 255)
        default: .accentColor
        }
    }

    var body: some View {
        let horizontal = stacked && !summary
        let layout = horizontal
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            : AnyLayout(VStackLayout(spacing: compact ? 9 : 12))

        layout {
            identity
                .frame(width: horizontal ? 100 : nil)
            details
                .frame(maxWidth: horizontal ? .infinity : nil)
        }
    }

    private var identity: some View {
        VStack(spacing: small ? 9 : 12) {
            if !summary { gauge }
            VStack(spacing: 3) {
                Text(option.name).font(small ? .headline : .title3.bold())
                    .accessibilityAddTraits(.isHeader)
                if let plan = snapshot?.plan {
                    Text(plan).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(provider.scope)
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .multilineTextAlignment(.center)
        }
    }

    private var details: some View {
        VStack(spacing: small ? 9 : 12) {
            VStack(spacing: small ? 7 : 10) {
                if hasSubscriptionLayout || inner != nil {
                    metric(inner, fallback: "Short term", outer: false)
                }
                if hasSubscriptionLayout || outer != nil {
                    metric(outer, fallback: "Weekly", outer: true)
                }
                if !summary {
                    ForEach(snapshot?.windows.filter { $0.id != inner?.id && $0.id != outer?.id } ?? []) {
                        metric($0, fallback: $0.title, outer: nil)
                    }
                }
            }
            status
            if let snapshot {
                if reading?.stale == false {
                    let confidenceNote = snapshot.confidence == .estimated ? " · Estimated" : ""
                    Text("Updated \(snapshot.updated.formatted(.dateTime.hour().minute().second()))\(confidenceNote)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help(snapshot.updated.formatted(date: .abbreviated, time: .standard))
                } else {
                    Text("Last refreshed \(snapshot.updated.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help(snapshot.updated.formatted(date: .abbreviated, time: .standard))
                }
            }
            if provider == .gemini, reading?.stale == true, reading?.issue != nil {
                Button(reconnectingGemini ? "Retrying Gemini…" : "Reconnect Gemini", action: reconnectGemini)
                    .controlSize(.small)
                    .disabled(reconnectingGemini)
                    .help("Open the Gemini usage page in your browser and retry the connection automatically.")
            }
        }
    }

    private var gauge: some View {
        let size: CGFloat = small ? 92 : 137
        return ZStack {
            ring(outer, diameter: size, width: small ? 6 : 8, tone: accent)
            ring(inner, diameter: size * 0.75, width: small ? 4 : 5, tone: accent.opacity(0.73))
            if let url = Bundle.main.url(forResource: provider.rawValue, withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                Image(nsImage: image).renderingMode(.template)
                    .resizable().scaledToFit().frame(width: size * 0.39, height: size * 0.39)
                    .foregroundStyle(accent)
            } else {
                Image(systemName: provider == .antigravity ? "sparkles" : "chart.bar")
                    .font(.system(size: size * 0.25))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func ring(_ window: UsageWindow?, diameter: CGFloat, width: CGFloat, tone: Color) -> some View {
        let fraction = (window?.percent(remaining: remaining) ?? 0) / 100
        let staleExpired = reading?.stale == true && (window?.isExpired(at: now) ?? false)
        return ZStack {
            Circle().strokeBorder(tone.opacity(0.15), lineWidth: width)
            Circle().inset(by: width / 2)
                .trim(from: 0, to: fraction)
                .stroke(tone.opacity(staleExpired ? 0.35 : 1), style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: fraction)
        }
        .frame(width: diameter, height: diameter)
    }

    private func metric(_ window: UsageWindow?, fallback: String, outer: Bool?) -> some View {
        let expired = reading?.stale == true && (window?.isExpired(at: now) ?? false)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if let outer {
                    Circle().strokeBorder(accent.opacity(outer ? 1 : 0.65), lineWidth: outer ? 2 : 1)
                        .frame(width: 8, height: 8).accessibilityHidden(true)
                }
                Text(window?.title ?? fallback)
                    .font(.caption.weight(.medium))
                Spacer(minLength: 4)
                if let window {
                    let decimalPlaces = (provider == .gemini || provider == .antigravity) ? 2 : 1
                    Text((window.percent(remaining: remaining) / 100)
                        .formatted(.percent.precision(.fractionLength(0...decimalPlaces))))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .opacity(expired ? 0.55 : 1)
                } else {
                    Text("Unavailable").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let window {
                let resetLabel: String = if expired, let reset = window.reset {
                    "Expired · reset \(reset.formatted(.dateTime.month(.abbreviated).day().hour().minute()))"
                } else {
                    window.countdown(at: now)
                }
                Text(resetLabel)
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    .help(window.reset?.formatted(date: .abbreviated, time: .shortened)
                        ?? (window.startsWhenUsed ? "The reset timer starts when usage begins" : "Reset timestamp unavailable"))
            }
        }
        .padding(.horizontal, small ? 8 : 11)
        .padding(.vertical, small ? 6 : 8)
        .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var status: some View {
        if let issue = reading?.issue {
            VStack(alignment: .leading, spacing: 4) {
                Label(reading?.stale == true ? "Stale · \(issue.title)" : issue.title,
                      systemImage: "exclamationmark.circle")
                    .font(.caption.weight(.semibold))
                if !compact {
                    Text(issue.detail(for: provider)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(issue.detail(for: provider))
        } else if reading?.stale == true {
            Label("Cached · awaiting update", systemImage: "clock.arrow.circlepath")
                .font(.caption).foregroundStyle(.secondary)
        } else if snapshot == nil {
            Text("Waiting for usage…").font(.caption).foregroundStyle(.secondary)
        } else if hasSubscriptionLayout && (inner == nil || outer == nil) {
            Text("The provider didn’t report this window.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
