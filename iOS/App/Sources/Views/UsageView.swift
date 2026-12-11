import SwiftUI
import VoiceIQCore

/// Cost for AssemblyAI, and for each retired provider while History still has
/// its calls.
/// Period totals, cost per action, and in Detailed the per-model table and
/// the most recent calls.
struct UsageView: View {
    enum Period: String, CaseIterable, Identifiable {
        case today, week, month, all
        var id: String { rawValue }
        var title: String {
            switch self {
            case .today: return "Today"
            case .week: return "Week"
            case .month: return "Month"
            case .all: return "All time"
            }
        }
        var start: Date? {
            let calendar = Calendar.current
            let now = Date()
            switch self {
            case .today: return calendar.startOfDay(for: now)
            case .week: return calendar.dateInterval(of: .weekOfYear, for: now)?.start
            case .month: return calendar.dateInterval(of: .month, for: now)?.start
            case .all: return nil
            }
        }
    }

    @State private var source = CostSource.chosen
    /// AssemblyAI and Gemini, plus each retired provider while it has rows (`reload`).
    @State private var sources = CostSource.allCases.filter(\.isCurrent)
    @State private var period: Period = .month
    @AppStorage("costPaneDetailed") private var detailed = false
    @State private var total = UsageStore.Total.zero
    @State private var byActivity: [(key: String, total: UsageStore.Total)] = []
    @State private var byModel: [(key: String, total: UsageStore.Total)] = []
    @State private var recent: [UsageRecord] = []

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    if sources.count > 4 {
                        // Five names don't fit one line on a phone.
                        Picker("Provider", selection: $source) {
                            ForEach(sources) { Text($0.displayName).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .tint(Theme.Colors.ink)
                    } else if sources.count > 1 {
                        SegmentSwitch(label: "Provider", selection: $source, options: sources.map { (label: $0.displayName, value: $0) })
                    }
                    SegmentSwitch(label: "Period", selection: $period, options: Period.allCases.map { (label: $0.title, value: $0) })
                    Card {
                        Text(money(total))
                            .font(Theme.Fonts.numeric(40, weight: 250)).foregroundStyle(Theme.Colors.ink)
                        Text("\(total.calls.formatted()) requests")
                            .font(Theme.Fonts.caption()).foregroundStyle(Theme.Colors.muted)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                if byActivity.isEmpty {
                    Text("No calls in this period").foregroundStyle(Theme.Colors.muted)
                }
                ForEach(byActivity, id: \.key) { item in
                    row(UsageActivity(rawValue: item.key)?.displayName ?? item.key, item.total)
                }
            } header: { SettingsSectionHeader("By action") }
            Section {
                Toggle("Detailed", isOn: $detailed)
            }
            if detailed {
                Section {
                    ForEach(byModel, id: \.key) { item in row(item.key, item.total) }
                } header: { SettingsSectionHeader("By model") }
                Section {
                    if recent.isEmpty {
                        Text("Nothing recorded yet").foregroundStyle(Theme.Colors.muted)
                    }
                    ForEach(recent) { record in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                                Text("\(record.activityValue.displayName) · \(record.stageValue?.displayName ?? record.stage)")
                                    .font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.ink)
                                Text("\(record.model) · \(UsageFormat.measure(record)) · \(record.at.formatted(date: .abbreviated, time: .shortened))")
                                    .font(Theme.Fonts.caption()).foregroundStyle(Theme.Colors.muted)
                            }
                            Spacer()
                            Text(money(record))
                                .font(Theme.Fonts.body()).monospacedDigit().foregroundStyle(Theme.Colors.ink)
                        }
                    }
                } header: { SettingsSectionHeader("Recent calls") }
            }
            Section {
                Text(footer)
                    .font(Theme.Fonts.footnote()).foregroundStyle(Theme.Colors.muted)
            }
        }
        .settingsPage(title: "Cost")
        .onAppear(perform: reload)
        .onChange(of: source) { _, _ in reload() }
        .onChange(of: period) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .gtUsageDidChange)
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)) { _ in reload() }
    }

    private var footer: String {
        let note = source.pricingNote
        return detailed ? note + " ≈ marks estimated tokens or an unpriced model." : note
    }

    private func row(_ name: String, _ total: UsageStore.Total) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(name).font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.ink)
                Text(detailed
                     ? (["\(total.calls) calls"] + [UsageFormat.measure(total)].compactMap { $0 }).joined(separator: " · ")
                     : "\(total.calls) calls")
                    .font(Theme.Fonts.caption()).foregroundStyle(Theme.Colors.muted)
            }
            Spacer()
            Text(money(total))
                .font(Theme.Fonts.body()).monospacedDigit().foregroundStyle(Theme.Colors.ink)
        }
    }

    private func reload() {
        guard let store = UsageMeter.store else { return }
        sources = CostSource.allCases.filter { $0.isCurrent || store.total(source: $0).calls > 0 }
        if !sources.contains(source) { source = .chosen }
        total = store.total(since: period.start, source: source)
        byActivity = store.totalsByActivity(since: period.start, source: source)
        byModel = store.totalsByModel(since: period.start, source: source)
        recent = store.recent(limit: 30, source: source)
    }

    private func money(_ total: UsageStore.Total) -> String {
        Self.money(total.costUSD, approximate: total.isApproximate)
    }

    private func money(_ record: UsageRecord) -> String {
        Self.money(record.costUSD, approximate: record.isEstimated || record.costUSD == nil)
    }

    /// Costs are fractions of a cent per dictation, so four decimals until a
    /// whole unit, two after.
    static func money(_ value: Double?, approximate: Bool = false) -> String {
        guard let value else { return "—" }
        let text = value >= 1 ? String(format: "$%.2f", value) : String(format: "$%.4f", value)
        return approximate ? "≈" + text : text
    }
}
