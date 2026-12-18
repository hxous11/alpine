import AppKit
import SwiftUI

struct PopoverActions {
    var refresh: () -> Void
    var resync: () -> Void
    var installUpdate: () -> Void
    var openSettings: () -> Void
    var toggleAwake: () -> Void
    var quit: () -> Void
}

private extension Color {
    static let track = Color(nsColor: .labelColor).opacity(0.1)
    static let muted = Color(nsColor: .secondaryLabelColor)
}

struct PopoverView: View {
    let store: UsageStore
    let awake: KeepAwake
    let prefs: Prefs
    let updater: Updater
    let actions: PopoverActions

    var accent: Color { Color(nsColor: prefs.accent) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            VStack(spacing: 0) {
                header
                updateBanner
                if let snap = store.display {
                    session(snap, now: ctx.date)
                    divider
                    weekly(snap)
                } else {
                    emptyState
                }
                divider
                awakeRow
                footer(now: ctx.date)
            }
        }
        .frame(width: 344)
        .font(.system(size: 13))
    }

    @ViewBuilder private var updateBanner: some View {
        switch updater.state {
        case .available(let v):
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(accent)
                Text("Alpine \(v) is available").fontWeight(.medium)
                Spacer()
                Button("Install", action: actions.installUpdate).controlSize(.small).buttonStyle(.borderedProminent).tint(accent)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.bottom, 6)
        case .downloading, .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(updater.state == .downloading ? "Downloading update…" : "Installing — Alpine will relaunch")
                Spacer()
            }
            .font(.system(size: 12)).foregroundStyle(Color.muted)
            .padding(.horizontal, 16).padding(.bottom, 8)
        default:
            EmptyView()
        }
    }

    private var divider: some View { Divider().padding(.horizontal, 16) }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            PeakLogo(color: accent).frame(width: 20, height: 20)
            Text("Alpine").font(.system(size: 15, weight: .semibold))
            if let plan = store.plan {
                Text(plan).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.muted)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.track, in: RoundedRectangle(cornerRadius: 5))
            }
            Spacer()
            IconButton(symbol: "arrow.clockwise", label: store.inBackoff ? "Anthropic asked Alpine to wait a few minutes" : "Refresh now",
                       spinning: store.isRefreshing, action: actions.refresh)
                .disabled(store.inBackoff)
            IconButton(symbol: "gearshape", label: "Settings", action: actions.openSettings)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
    }

    // MARK: Session

    private func session(_ snap: UsageSnapshot, now: Date) -> some View {
        let s = snap.session
        let pct = s?.utilization ?? 0
        let tone = Self.tone(pct, accent: accent)
        let pace = Pace(window: s, now: now)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Current session"); Spacer(); Text("5-hour window")
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)

            HStack(alignment: .bottom) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int(pct.rounded()))%").font(.system(size: 40, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("used").foregroundStyle(Color.muted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(s?.resetsAt == nil ? "Not started" : "Resets in \(Fmt.countdown(to: s?.resetsAt, now: now))")
                        .fontWeight(.semibold).monospacedDigit()
                    if let r = s?.resetsAt {
                        Text("at \(Fmt.time(r, use24h: prefs.use24h))").font(.system(size: 12)).foregroundStyle(Color.muted).monospacedDigit()
                    }
                }
            }.padding(.top, 6)

            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.track)
                    Capsule().fill(tone).frame(width: max(pct > 0 ? 8 : 0, g.size.width * min(1, pct / 100)))
                    if let f = Pace.elapsedFraction(s, now: now) {
                        RoundedRectangle(cornerRadius: 1).fill(Color.primary).frame(width: 2, height: 16)
                            .offset(x: max(0, g.size.width * f - 1))
                            .help("Time elapsed in this window")
                    }
                }
            }.frame(height: 8).padding(.top, 12)

            HStack(spacing: 6) {
                Circle().fill(paceColor(pace)).frame(width: 7, height: 7)
                Text(paceText(pace, s)).foregroundStyle(Color.primary.opacity(0.8))
            }.font(.system(size: 12)).padding(.top, 10)

            if let err = store.errorMessage {
                Text(err).font(.system(size: 11)).foregroundStyle(Color(nsColor: .alpineWarning)).padding(.top, 6)
            }
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
    }

    private func paceText(_ p: Pace, _ s: UsageWindow?) -> String {
        switch p.kind {
        case .reached: return "Limit reached · back at \(Fmt.time(s?.resetsAt, use24h: prefs.use24h))"
        case .ahead: return "Ahead of pace · limit around \(Fmt.time(p.hitAt, use24h: prefs.use24h))"
        case .onPace: return s?.utilization == 0 ? "No usage in this window yet" : "On pace · about \(min(p.projectedPercent, 100))% by reset"
        case .unknown: return "Starts with your next message"
        }
    }

    private func paceColor(_ p: Pace) -> Color {
        switch p.kind {
        case .reached: return Color(nsColor: .alpineCritical)
        case .ahead: return Color(nsColor: .alpineWarning)
        case .onPace: return Color(nsColor: .alpineGood)
        case .unknown: return Color.muted
        }
    }

    static func tone(_ pct: Double, accent: Color) -> Color {
        pct >= 90 ? Color(nsColor: .alpineCritical) : pct >= 75 ? Color(nsColor: .alpineWarning) : accent
    }

    // MARK: Weekly

    private func weekly(_ snap: UsageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Weekly limits"); Spacer()
                if let r = snap.weekly?.resetsAt { Text("Resets \(Fmt.dayTime(r, use24h: prefs.use24h))").monospacedDigit() }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                limitRow("All models", snap.weekly?.utilization, primary: true)
                if prefs.showOpus, let o = snap.opus { limitRow("Opus", o.utilization, primary: false) }
                if prefs.showOpus, let so = snap.sonnet, so.utilization > 0 { limitRow("Sonnet", so.utilization, primary: false) }
            }.padding(.top, 10)

            if prefs.showHistory {
                let days = History.lastSevenDays()
                let peak = max(10, days.map(\.1).max() ?? 10)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                        VStack(spacing: 4) {
                            ZStack(alignment: .bottom) {
                                Color.clear
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(d.2 ? accent : Color(nsColor: .tertiaryLabelColor).opacity(0.6))
                                    .frame(height: max(3, 28 * d.1 / peak))
                            }.frame(height: 28)
                            Text(d.0).font(.system(size: 10, weight: d.2 ? .bold : .medium)).foregroundStyle(Color.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .help("\(Int(d.1.rounded()))% of the weekly limit")
                    }
                }.padding(.top, 14)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    @ViewBuilder
    private func limitRow(_ name: String, _ value: Double?, primary: Bool) -> some View {
        let v = value ?? 0
        GridRow {
            Text(name).frame(width: 78, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.track)
                    Capsule().fill(primary ? (v >= 75 ? Self.tone(v, accent: accent) : Color.primary) : Color.muted)
                        .frame(width: max(v > 0 ? 6 : 0, g.size.width * min(1, v / 100)))
                }
            }.frame(height: 6)
            Text(value == nil ? "–" : "\(Int(v.rounded()))%").fontWeight(.semibold).monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
    }

    // MARK: Empty / signed out

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.errorMessage == nil ? "Loading your usage…" : "Can't read your usage yet").font(.system(size: 15, weight: .semibold))
            Text(store.errorMessage ?? "Alpine reads the login Claude Code already has on this Mac.")
                .foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            if store.isSignedOut {
                Text("Run `claude` in Terminal and sign in with your Claude account, then try again.")
                    .font(.system(size: 12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            if store.errorMessage != nil {
                Button("Resync", action: actions.resync).controlSize(.regular).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 16)
    }

    // MARK: Keep awake

    private var awakeRow: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(awake.isHolding ? Color(nsColor: .alpineAwake).opacity(0.15) : Color.track)
                .frame(width: 32, height: 32)
                .overlay(Image(systemName: awake.isHolding ? "sun.max" : "moon.zzz")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(awake.isHolding ? Color(nsColor: .alpineAwake) : Color.muted))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text("Keep awake").fontWeight(.semibold)
                    Text(" · \(prefs.awakeMode == .off ? prefs.lastActiveMode.label : prefs.awakeMode.label)").foregroundStyle(Color.muted)
                }
                Text(awake.statusText).font(.system(size: 12)).foregroundStyle(Color.muted).lineLimit(2)
            }
            Spacer(minLength: 0)
            Toggle("Keep awake", isOn: Binding(get: { prefs.awakeMode != .off }, set: { _ in actions.toggleAwake() }))
                .toggleStyle(.switch).labelsHidden().tint(accent).controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    // MARK: Footer

    private var footerHelp: String {
        if case .rateLimited(let until) = store.connection, store.inBackoff {
            return "From Anthropic's usage service. Anthropic asked Alpine to wait; next check in \(Fmt.countdown(to: until))."
        }
        return "From Anthropic's usage service"
    }

    private func footer(now: Date) -> some View {
        HStack {
            Text("Updated \(Fmt.ago(store.snapshot?.fetchedAt, now: now))").monospacedDigit().lineLimit(1).fixedSize()
                .help(store.source == .claudeCode ? "Live from Claude Code" : footerHelp)
            if store.source == .claudeCode && store.bridgeIsLive {
                Circle().fill(Color(nsColor: .alpineGood)).frame(width: 6, height: 6).help("Live from Claude Code")
            }
            Spacer()
            Button(action: actions.resync) {
                Text(store.isRefreshing ? "SYNCING…" : "RESYNC").font(.system(size: 11, weight: .bold)).tracking(0.6)
                    .lineLimit(1).fixedSize()
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain).disabled(store.isRefreshing)
            .help("Re-read your Claude Code login and fetch fresh numbers")
            .padding(.trailing, 12)
            Link("Usage page", destination: URL(string: "https://claude.ai/settings/usage")!).foregroundStyle(accent)
            Button("Quit", action: actions.quit).buttonStyle(.plain).padding(.leading, 12)
        }
        .font(.system(size: 12)).foregroundStyle(Color.muted)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.primary.opacity(0.035))
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var spinning = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(spinning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: spinning)
                .frame(width: 28, height: 28)
                .background(hover ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Color.muted)
        .onHover { hover = $0 }
        .help(label).accessibilityLabel(label)
    }
}

struct PeakLogo: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 20
            var m = Path()
            m.move(to: CGPoint(x: 1.5 * s, y: 16.5 * s)); m.addLine(to: CGPoint(x: 7.5 * s, y: 6 * s))
            m.addLine(to: CGPoint(x: 10.5 * s, y: 11 * s)); m.addLine(to: CGPoint(x: 12.5 * s, y: 8 * s))
            m.addLine(to: CGPoint(x: 18.5 * s, y: 16.5 * s)); m.closeSubpath()
            ctx.fill(m, with: .color(color))
            var snow = Path()
            snow.move(to: CGPoint(x: 7.5 * s, y: 6 * s)); snow.addLine(to: CGPoint(x: 5.6 * s, y: 9.3 * s))
            snow.addLine(to: CGPoint(x: 7.1 * s, y: 8.8 * s)); snow.addLine(to: CGPoint(x: 8.1 * s, y: 9.9 * s))
            snow.addLine(to: CGPoint(x: 9.1 * s, y: 8.3 * s)); snow.closeSubpath()
            ctx.fill(snow, with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}
