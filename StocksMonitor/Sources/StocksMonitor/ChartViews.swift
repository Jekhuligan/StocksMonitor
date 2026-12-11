import Charts
import SwiftUI

/// Мини-график для карточек: одна серия, без осей и легенды (название — в заголовке карточки).
struct Sparkline: View {
    let values: [Double]
    let color: Color

    private struct P: Identifiable { let id: Int; let v: Double }

    var body: some View {
        let pts = values.enumerated().map { P(id: $0.offset, v: $0.element) }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.08, 0.0001)
        Chart(pts) { p in
            AreaMark(x: .value("День", p.id),
                     yStart: .value("Мин", lo - pad),
                     yEnd: .value("Цена", p.v))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0)],
                                                startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("День", p.id), y: .value("Цена", p.v))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .accessibilityLabel("График цены за 3 месяца")
    }
}

/// Большой график цены: линия с SMA50/SMA200 или японские свечи,
/// переключатель периода D / W / M / Y / ∞ и перекрестие с подсказкой.
///
/// D и W — внутридневные: за день свечи по 5 минут, за неделю по 30 минут.
/// M, Y и ∞ — дневные свечи из общего снимка.
struct PriceChart: View {
    let snap: Snapshot
    var currency: String = ""
    /// Тикер для внутридневной истории: у KASE-бумаг это GDR/ADR на Yahoo.
    var historyTicker: String = ""

    @State private var period: TrendPeriod = .year
    @State private var style: ChartStyle = .line
    @State private var selected: Date?
    @State private var intraday: [Candle] = []
    @State private var loadedPeriod: TrendPeriod?
    @State private var loading = false

    init(snap: Snapshot, currency: String = "", historyTicker: String = "",
         initialPeriod: TrendPeriod = .year) {
        self.snap = snap
        self.currency = currency
        self.historyTicker = historyTicker
        _period = State(initialValue: initialPeriod)
    }

    enum ChartStyle: String, CaseIterable, Identifiable {
        case line = "Линия"
        case candles = "Свечи"
        var id: Self { self }
    }

    private struct Pt: Identifiable {
        let id: String
        let date: Date
        let series: String
        let value: Double
    }

    private static let seriesOrder = ["Цена", "SMA50", "SMA200"]

    // MARK: - Данные

    private var isIntraday: Bool { period.intradaySpec != nil }

    private var hasOHLC: Bool {
        isIntraday ? intraday.contains { $0.high > $0.low } : snap.hasOHLC
    }

    /// Дневные бары выбранного периода (для M/Y/∞).
    private var window: Range<Int> {
        let n = snap.closes.count
        let want = min(period.chartBars ?? n, n)
        return max(0, n - want)..<n
    }

    /// Свечи, которые рисуем: внутридневные, дневные за период или вся история.
    private var candles: [Candle] {
        if isIntraday { return intraday }
        if period == .all { return snap.historyCandles }
        let n = snap.candles.count
        guard n > 0 else { return [] }
        let want = min(period.chartBars ?? n, n)
        return Array(snap.candles[max(0, n - want)..<n])
    }

    private var points: [Pt] {
        if isIntraday {
            return intraday.enumerated().map {
                Pt(id: "i\($0.offset)", date: $0.element.date, series: "Цена", value: $0.element.close)
            }
        }
        if period == .all {
            return snap.historyCandles.enumerated().map {
                Pt(id: "h\($0.offset)", date: $0.element.date, series: "Цена", value: $0.element.close)
            }
        }
        var out: [Pt] = []
        for i in window {
            let d = snap.dates[i]
            out.append(Pt(id: "p\(i)", date: d, series: "Цена", value: snap.closes[i]))
            if let v = snap.sma50Series[i] { out.append(Pt(id: "a\(i)", date: d, series: "SMA50", value: v)) }
            if let v = snap.sma200Series[i] { out.append(Pt(id: "b\(i)", date: d, series: "SMA200", value: v)) }
        }
        return out
    }

    private var selectedCandle: Candle? {
        guard let selected else { return nil }
        return candles.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    private var candleWidth: CGFloat {
        max(1.5, min(9, 620 / CGFloat(max(1, candles.count))))
    }

    private var isShortHistory: Bool { snap.closes.count < 252 }

    private var hasSMA50: Bool { snap.sma50Series.contains { $0 != nil } }
    private var hasSMA200: Bool { snap.sma200Series.contains { $0 != nil } }

    // MARK: - Вид

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if style == .candles { candleLegend } else { legend }
                Spacer(minLength: 8)
                if hasOHLC {
                    Picker("Вид", selection: $style) {
                        ForEach(ChartStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 132)
                    .help("Линия — цена закрытия со средними. Свечи — открытие, максимум, минимум и закрытие.")
                }
                PeriodSwitch(period: $period)
            }

            if isIntraday && intraday.isEmpty {
                placeholder
            } else {
                chart.frame(minHeight: 240)
            }

            if let spec = period.intradaySpec {
                Label(spec.interval == "5m"
                      ? "Внутридневной график: свечи по 5 минут за текущую сессию."
                      : "Внутридневной график: свечи по 30 минут за последние 5 торговых дней.",
                      systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if isShortHistory {
                Label("История с \(snap.dates.first?.formatted(date: .abbreviated, time: .omitted) ?? "—"): \(snap.closes.count) торговых дней. Длинные периоды и SMA200 появятся, когда наберётся история.",
                      systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: period) { await loadIntradayIfNeeded() }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.04))
            if loading {
                ProgressView().controlSize(.small)
            } else {
                Text("Внутридневных данных нет").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 240)
    }

    private var chart: some View {
        Chart {
            if style == .candles {
                ForEach(candles) { c in candleMarks(c) }
            } else {
                ForEach(points) { p in lineMark(p) }
            }
            if let c = selectedCandle {
                RuleMark(x: .value("Дата", c.date))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        style == .candles ? AnyView(candleTooltip(c)) : AnyView(lineTooltip(c))
                    }
                if style == .line {
                    PointMark(x: .value("Дата", c.date), y: .value("Значение", c.close))
                        .symbolSize(70)
                        .foregroundStyle(Palette.price)
                }
            }
        }
        .chartForegroundStyleScale(domain: Self.seriesOrder, range: [Palette.price, Palette.sma50, Palette.sma200])
        .chartLegend(.hidden)   // своя легенда выше: с типом линии
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXSelection(value: $selected)
        .chartYAxis {
            AxisMarks(position: .trailing) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3])).foregroundStyle(.secondary.opacity(0.4))
                AxisValueLabel().foregroundStyle(.secondary)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisValueLabel(format: axisFormat)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Подпись оси: время для дня, дата для недели и месяца, месяц для года.
    private var axisFormat: Date.FormatStyle {
        switch period {
        case .day: .dateTime.hour().minute()
        case .week, .month: .dateTime.day().month(.abbreviated)
        case .year, .all: .dateTime.month(.abbreviated)
        }
    }

    // MARK: - Метки

    @ChartContentBuilder
    private func lineMark(_ p: Pt) -> some ChartContent {
        LineMark(x: .value("Дата", p.date), y: .value("Значение", p.value),
                 series: .value("Серия", p.series))
            .foregroundStyle(by: .value("Серия", p.series))
            .lineStyle(p.series == "Цена"
                       ? StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                       : StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4]))
            .interpolationMethod(p.series == "Цена" ? .monotone : .linear)
    }

    /// Одна японская свеча: тонкая тень (минимум–максимум) и тело (открытие–закрытие).
    @ChartContentBuilder
    private func candleMarks(_ c: Candle) -> some ChartContent {
        let color = c.isUp ? Palette.up : Palette.down
        // У «доджи» тело нулевой высоты — растягиваем его, иначе свеча не видна.
        let eps = max((c.high - c.low) * 0.08, 0.0001)
        let flat = c.bodyHigh - c.bodyLow < eps * 0.5
        let bodyLow = flat ? c.bodyLow - eps / 2 : c.bodyLow
        let bodyHigh = flat ? c.bodyHigh + eps / 2 : c.bodyHigh
        RuleMark(x: .value("Дата", c.date),
                 yStart: .value("Минимум", c.low),
                 yEnd: .value("Максимум", c.high))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .foregroundStyle(color)
        RectangleMark(x: .value("Дата", c.date),
                      yStart: .value("Открытие", bodyLow),
                      yEnd: .value("Закрытие", bodyHigh),
                      width: .fixed(candleWidth))
            .foregroundStyle(color)
    }

    // MARK: - Легенда и подсказки

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem("Цена", Palette.price, dashed: false)
            if !isIntraday, period != .all, hasSMA50 { legendItem("SMA50", Palette.sma50, dashed: true) }
            if !isIntraday, period != .all, hasSMA200 { legendItem("SMA200", Palette.sma200, dashed: true) }
        }
        .font(.caption)
    }

    private var candleLegend: some View {
        HStack(spacing: 14) {
            candleLegendItem("рост", Palette.up)
            candleLegendItem("падение", Palette.down)
        }
        .font(.caption)
    }

    private func legendItem(_ name: String, _ color: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Path { p in p.move(to: CGPoint(x: 0, y: 4)); p.addLine(to: CGPoint(x: 18, y: 4)) }
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [4, 3] : []))
                .frame(width: 18, height: 8)
            Text(name).foregroundStyle(.secondary)
        }
    }

    private func candleLegendItem(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 8, height: 13)
            Text(name).foregroundStyle(.secondary)
        }
    }

    private func lineTooltip(_ c: Candle) -> some View {
        let index = (!isIntraday && period != .all) ? snap.dates.firstIndex(of: c.date) : nil
        return VStack(alignment: .leading, spacing: 3) {
            Text(dateTitle(c.date)).font(.caption.weight(.semibold))
            row("Цена", c.close, Palette.price)
            if let i = index {
                if let v = snap.sma50Series[i] { row("SMA50", v, Palette.sma50) }
                if let v = snap.sma200Series[i] { row("SMA200", v, Palette.sma200) }
            }
        }
        .padding(10)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
    }

    /// Подсказка для свечи: открытие, максимум, минимум, закрытие.
    private func candleTooltip(_ c: Candle) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(dateTitle(c.date)).font(.caption.weight(.semibold))
            candleRow("Открытие", c.open)
            candleRow("Максимум", c.high)
            candleRow("Минимум", c.low)
            HStack(spacing: 6) {
                Circle().fill(c.isUp ? Palette.up : Palette.down).frame(width: 7, height: 7)
                Text("Закрытие").foregroundStyle(.secondary)
                Spacer(minLength: 10)
                Text("\(Fmt.num(c.close)) \(currency)").monospacedDigit()
            }
            .font(.caption)
        }
        .padding(10)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
    }

    private func dateTitle(_ d: Date) -> String {
        period == .day
            ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(date: .abbreviated, time: .omitted)
    }

    private func row(_ name: String, _ v: Double, _ c: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 10)
            Text("\(Fmt.num(v)) \(currency)").monospacedDigit()
        }
        .font(.caption)
    }

    private func candleRow(_ name: String, _ v: Double) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 10)
            Text("\(Fmt.num(v)) \(currency)").monospacedDigit()
        }
        .font(.caption)
    }

    // MARK: - Внутридневная история

    private func loadIntradayIfNeeded() async {
        guard let spec = period.intradaySpec, !historyTicker.isEmpty else { return }
        if loadedPeriod == period, !intraday.isEmpty { return }
        loading = true
        defer { loading = false }
        let d = try? await YahooClient.fetch(historyTicker, range: spec.range, interval: spec.interval)
        if Task.isCancelled { return }
        guard let d else {
            intraday = []
            loadedPeriod = period
            return
        }
        let bars = d.bars
        if Task.isCancelled { return }
        // У KASE-бумаг внутридневная история — это GDR на LSE в другой валюте.
        // Масштабируем к текущей цене биржи, как это сделано для дневного снимка.
        var scale = 1.0
        if historyTicker != snap.ticker, let last = bars.last?.close, last > 0, snap.price > 0 {
            scale = snap.price / last
        }
        intraday = bars.map {
            Candle(date: $0.date,
                   open: ($0.open ?? $0.close) * scale,
                   high: ($0.high ?? $0.close) * scale,
                   low: ($0.low ?? $0.close) * scale,
                   close: $0.close * scale)
        }
        loadedPeriod = period
    }
}
