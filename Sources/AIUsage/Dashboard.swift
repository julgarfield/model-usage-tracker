import SwiftUI
import UsageCore

struct Dashboard: View {
    @ObservedObject var settings: Preferences
    @ObservedObject var monitor: Monitor
    let compact: Bool
    let showDashboard: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    HStack(alignment: .top, spacing: compact ? 12 : 24) {
                        ForEach(Provider.allCases) { provider in
                            ProviderCard(
                                provider: provider, reading: monitor.readings[provider],
                                enabled: settings.isEnabled(provider), remaining: settings.remaining,
                                compact: compact, now: timeline.date
                            )
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, compact ? 14 : 30)
                    .padding(.vertical, compact ? 17 : 29)
                }
            }
            Divider()
            footer
        }
        .background(.background)
        .frame(minWidth: compact ? 525 : 665, minHeight: compact ? 400 : 535)
        .frame(width: compact ? 525 : nil, height: compact ? 400 : nil)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 13) {
            VStack(alignment: .leading, spacing: 3) {
                Text("AI Usage").font(compact ? .title2.bold() : .largeTitle.bold())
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
                if compact {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon)
                }
            }
            .disabled(monitor.isRefreshing || !Provider.allCases.contains(where: settings.isEnabled))
            .help("Refresh usage (⌘R)")
            SettingsLink {
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
            }
            .help("Settings (⌘,)")
        }
        .controlSize(compact ? .regular : .large)
        .padding(.horizontal, compact ? 17 : 30)
        .padding(.top, compact ? 15 : 37)
        .padding(.bottom, compact ? 13 : 20)
    }

    private var footer: some View {
        HStack(spacing: 7) {
            Image(systemName: "clock").accessibilityHidden(true)
            if let updated = monitor.lastUpdate {
                Text("Last updated \(updated.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
            } else {
                Text("No successful update yet")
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
        .padding(.horizontal, compact ? 17 : 30)
        .padding(.vertical, compact ? 10 : 13)
    }
}

private struct ProviderCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let provider: Provider
    let reading: Monitor.Reading?
    let enabled: Bool
    let remaining: Bool
    let compact: Bool
    let now: Date

    private var snapshot: UsageSnapshot? { enabled ? reading?.snapshot : nil }

    private var accent: Color {
        switch provider {
        case .codex: Color(red: 16 / 255, green: 163 / 255, blue: 127 / 255)
        case .claude: Color(red: 217 / 255, green: 119 / 255, blue: 87 / 255)
        case .gemini: Color(red: 66 / 255, green: 133 / 255, blue: 244 / 255)
        }
    }

    var body: some View {
        VStack(spacing: compact ? 9 : 12) {
            gauge
            VStack(spacing: 3) {
                Text(provider.name).font(compact ? .headline : .title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(snapshot?.plan ?? provider.tier)
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(provider.scope)
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if enabled {
                VStack(spacing: compact ? 7 : 10) {
                    metric(snapshot?.shortTerm, fallback: "Short term", outer: false)
                    metric(snapshot?.weekly, fallback: "Weekly", outer: true)
                    ForEach(snapshot?.windows.filter { $0.id != snapshot?.shortTerm?.id && $0.id != snapshot?.weekly?.id } ?? []) {
                        metric($0, fallback: $0.title, outer: nil)
                    }
                }
                status
                if let snapshot, reading?.stale == false {
                    Text("Updated \(snapshot.updated.formatted(.dateTime.hour().minute().second()))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help(snapshot.updated.formatted(date: .abbreviated, time: .standard))
                }
            } else {
                Label("Disabled", systemImage: "pause.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var gauge: some View {
        let size: CGFloat = compact ? 92 : 137
        return ZStack {
            ring(snapshot?.weekly, diameter: size, width: compact ? 6 : 8, tone: accent)
            ring(snapshot?.shortTerm, diameter: size * 0.75, width: compact ? 4 : 5, tone: accent.opacity(0.73))
            if let url = Bundle.main.url(forResource: provider.rawValue, withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                Image(nsImage: image).renderingMode(.template)
                    .resizable().scaledToFit().frame(width: size * 0.39, height: size * 0.39)
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityHidden(true)
    }

    private func ring(_ window: UsageWindow?, diameter: CGFloat, width: CGFloat, tone: Color) -> some View {
        let fraction = (window?.percent(remaining: remaining) ?? 0) / 100
        return ZStack {
            Circle().strokeBorder(accent.opacity(enabled ? 0.15 : 0.10), lineWidth: width)
            Circle().inset(by: width / 2)
                .trim(from: 0, to: fraction)
                .stroke(tone, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: fraction)
        }
        .frame(width: diameter, height: diameter)
    }

    private func metric(_ window: UsageWindow?, fallback: String, outer: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if let outer {
                    Circle().strokeBorder(accent.opacity(outer ? 1 : 0.65), lineWidth: outer ? 2 : 1)
                        .frame(width: 8, height: 8).accessibilityHidden(true)
                }
                Text(window?.title ?? fallback)
                    .font(.caption.weight(.medium))
                Spacer(minLength: 4)
                if let window {
                    let decimalPlaces = provider == .gemini ? 2 : 1
                    Text((window.percent(remaining: remaining) / 100)
                        .formatted(.percent.precision(.fractionLength(0...decimalPlaces))))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Text("Unavailable").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let window {
                Text(window.countdown(at: now))
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    .help(window.reset?.formatted(date: .abbreviated, time: .shortened) ?? "Reset timestamp unavailable")
            }
        }
        .padding(.horizontal, compact ? 8 : 11)
        .padding(.vertical, compact ? 6 : 8)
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
        } else if snapshot?.shortTerm == nil || snapshot?.weekly == nil {
            Text("The provider didn’t report this window.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
