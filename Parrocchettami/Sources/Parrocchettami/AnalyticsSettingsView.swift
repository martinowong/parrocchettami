import Charts
import SwiftUI

struct AnalyticsSettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @EnvironmentObject private var history: HistoryManager

    @State private var metric: AnalyticsMetric = .minutes
    @State private var selectedDay: Date?

    private var dailyStats: [DailyTranscriptionStats] {
        TranscriptionAnalytics.dailyStats(from: history.entries)
    }

    private var allTimeAudioDuration: TimeInterval {
        history.entries.compactMap(\.audioDuration).reduce(0, +)
    }

    private var allTimeWordCount: Int {
        history.entries.reduce(0) {
            $0 + TranscriptionAnalytics.wordCount(for: $1)
        }
    }

    private var periodSummary: TranscriptionActivitySummary {
        TranscriptionAnalytics.summary(from: dailyStats)
    }

    private var hasChartData: Bool {
        dailyStats.contains {
            metric == .minutes ? $0.audioDuration > 0 : $0.wordCount > 0
        }
    }

    private var selectedStats: DailyTranscriptionStats? {
        guard let selectedDay else { return nil }
        return dailyStats.first { Calendar.current.isDate($0.day, inSameDayAs: selectedDay) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                activityHeader
                summaryCards
                chartPanel
                privacyNote
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: normalizeSelection)
        .onChange(of: dailyStats) { _, _ in
            normalizeSelection()
        }
    }

    private var activityHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Activity on this Mac")
                .font(.title2.weight(.semibold))
            Text("A private summary built from the transcripts saved in your History.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var summaryCards: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                audioSummaryCard
                wordsSummaryCard
            }

            VStack(spacing: 12) {
                audioSummaryCard
                wordsSummaryCard
            }
        }
    }

    private var audioSummaryCard: some View {
        summaryCard(
            title: "Audio transcribed",
            value: Self.formattedDuration(allTimeAudioDuration, locale: locale),
            symbol: "waveform",
            tint: .blue
        )
    }

    private var wordsSummaryCard: some View {
        summaryCard(
            title: "Words transcribed",
            value: allTimeWordCount.formatted(.number.locale(locale)),
            symbol: "text.word.spacing",
            tint: .purple
        )
    }

    private var chartPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            chartHeader

            if hasChartData {
                activityChart
                selectedDayInspector
            } else {
                emptyChartState
            }
        }
        .padding(18)
        .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.07))
        }
    }

    private var chartHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                periodTitle
                Spacer(minLength: 16)
                metricPicker
            }

            VStack(alignment: .leading, spacing: 10) {
                periodTitle
                metricPicker
            }
        }
    }

    private var periodTitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Last 7 days")
                .font(.headline)
            Text(periodDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var metricPicker: some View {
        Picker("Chart metric", selection: $metric) {
            ForEach(AnalyticsMetric.allCases) { metric in
                Text(metric.title).tag(metric)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 230)
        .accessibilityLabel("Activity chart metric")
    }

    private var activityChart: some View {
        Chart(dailyStats) { item in
            activityBar(for: item)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { value in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                AxisTick()
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading)
        }
        .chartYScale(domain: 0...(max(metric.maximum(in: dailyStats) * 1.18, 1)))
        .chartXSelection(value: $selectedDay)
        .frame(minHeight: 210, idealHeight: 235)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: metric)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(metric.title) transcribed during the last seven days")
    }

    @ChartContentBuilder
    private func activityBar(for item: DailyTranscriptionStats) -> some ChartContent {
        BarMark(
            x: .value("Date", item.day, unit: .day),
            y: .value(metric.title, metric.value(for: item))
        )
        .foregroundStyle(
            Color.accentColor.opacity(
                selectedDay == nil || isSelected(item.day) ? 1 : 0.46
            )
        )
        .cornerRadius(5)
        .annotation(position: .top, spacing: 5) {
            if isSelected(item.day) {
                Text(metric.compactValue(for: item, locale: locale))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(Self.fullDate(item.day, locale: locale))
        .accessibilityValue(metric.accessibilityValue(for: item, locale: locale))
    }

    private var selectedDayInspector: some View {
        Group {
            if let stats = selectedStats {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(Self.fullDate(stats.day, locale: locale))
                            .font(.callout.weight(.semibold))
                        Spacer()
                        inspectorValues(stats)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(Self.fullDate(stats.day, locale: locale))
                            .font(.callout.weight(.semibold))
                        inspectorValues(stats)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    "\(Self.fullDate(stats.day, locale: locale)), "
                    + "\(Self.formattedDuration(stats.audioDuration, locale: locale)) of audio, "
                    + "\(stats.wordCount.formatted(.number.locale(locale))) words"
                )
            } else {
                Label("Select a bar to inspect that day", systemImage: "cursorarrow.click")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHint("Click or drag across the chart to select a date.")
            }
        }
        .padding(.top, 2)
    }

    private func inspectorValues(_ stats: DailyTranscriptionStats) -> some View {
        HStack(spacing: 14) {
            Label(Self.formattedDuration(stats.audioDuration, locale: locale), systemImage: "waveform")
            Label(stats.wordCount.formatted(.number.locale(locale)), systemImage: "text.word.spacing")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
    }

    private var emptyChartState: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(emptyStateTitle)
                .font(.headline)
            Text(emptyStateDescription)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 230)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }

    private var privacyNote: some View {
        Label(
            "Activity stays on this Mac. It is calculated from your saved transcript history and is never sent anywhere.",
            systemImage: "lock.fill"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func summaryCard(
        title: String,
        value: String,
        symbol: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.title3.weight(.semibold))
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)")
    }

    private var periodDescription: String {
        switch periodSummary.activeDayCount {
        case 0:
            return "No saved activity in this period"
        case 1:
            return "1 active day in this period"
        default:
            return "\(periodSummary.activeDayCount.formatted(.number.locale(locale))) active days in this period"
        }
    }

    private var emptyStateTitle: String {
        history.entries.isEmpty ? "No local activity yet" : "No \(metric.title.lowercased()) this week"
    }

    private var emptyStateDescription: String {
        if history.entries.isEmpty {
            return "Complete a transcription and keep it in History to start your private activity summary."
        }
        return metric == .minutes
            ? "Saved transcripts without audio duration can still contribute to your word activity."
            : "Completed transcriptions with saved text will appear here."
    }

    private func normalizeSelection() {
        if let selectedDay,
           dailyStats.contains(where: { Calendar.current.isDate($0.day, inSameDayAs: selectedDay) }) {
            return
        }

        let activeDays = dailyStats.filter(\.hasActivity)
        selectedDay = activeDays.count == 1 ? activeDays[0].day : nil
    }

    private func isSelected(_ date: Date) -> Bool {
        guard let selectedDay else { return false }
        return Calendar.current.isDate(date, inSameDayAs: selectedDay)
    }

    fileprivate static func formattedDuration(_ duration: TimeInterval, locale: Locale) -> String {
        guard duration > 0 else {
            return Measurement(value: 0, unit: UnitDuration.minutes)
                .formatted(.measurement(width: .abbreviated).locale(locale))
        }

        let formatter = DateComponentsFormatter()
        formatter.calendar = {
            var calendar = Calendar.current
            calendar.locale = locale
            return calendar
        }()
        formatter.allowedUnits = duration >= 3_600 ? [.hour, .minute] : (duration >= 60 ? [.minute] : [.second])
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: duration) ?? "\(Int(duration.rounded()))s"
    }

    private static func fullDate(_ date: Date, locale: Locale) -> String {
        date.formatted(
            .dateTime
                .weekday(.wide)
                .month(.wide)
                .day()
                .year()
                .locale(locale)
        )
    }
}

private enum AnalyticsMetric: String, CaseIterable, Identifiable {
    case minutes
    case words

    var id: String { rawValue }

    var title: String {
        switch self {
        case .minutes: "Minutes"
        case .words: "Words"
        }
    }

    func value(for stats: DailyTranscriptionStats) -> Double {
        switch self {
        case .minutes: stats.minutes
        case .words: Double(stats.wordCount)
        }
    }

    func maximum(in stats: [DailyTranscriptionStats]) -> Double {
        stats.map(value(for:)).max() ?? 0
    }

    func accessibilityValue(for stats: DailyTranscriptionStats, locale: Locale) -> String {
        switch self {
        case .minutes:
            return AnalyticsSettingsView.formattedDuration(stats.audioDuration, locale: locale) + " of audio"
        case .words:
            return "\(stats.wordCount.formatted(.number.locale(locale))) words"
        }
    }

    func compactValue(for stats: DailyTranscriptionStats, locale: Locale) -> String {
        switch self {
        case .minutes:
            return stats.minutes.formatted(
                .number
                    .locale(locale)
                    .precision(.fractionLength(0...1))
            ) + " min"
        case .words:
            return stats.wordCount.formatted(.number.locale(locale))
        }
    }
}
