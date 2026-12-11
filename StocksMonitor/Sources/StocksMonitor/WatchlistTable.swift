import SwiftUI

/// Список «К покупке» строками: тикер, цена, изменение за выбранный период, просадка, цель.
/// Плитка подсвечивается цветом тренда: зелёный — цена выше, чем была за период,
/// красный — ниже. Так видно направление, а не только текущую цену.
struct WatchlistTable: View {
    let rows: [StockRow]
    let period: TrendPeriod
    let thresholds: Thresholds
    var onOpen: (StockRow) -> Void
    var onEdit: (StockRow) -> Void
    var onBuy: (StockRow) -> Void
    var onDelete: (StockRow) -> Void

    @State private var width: CGFloat = 0

    private var density: TableDensity { TableDensity(width: width) }

    private let priceWidth: CGFloat = 100
    private let periodWidth: CGFloat = 90
    private let ddWidth: CGFloat = 70
    private let targetWidth: CGFloat = 80
    private let liqWidth: CGFloat = 104
    private let entryWidth: CGFloat = 104

    var body: some View {
        VStack(spacing: 8) {
            header
            ForEach(rows) { row in
                WatchlistRow(row: row, period: period, thresholds: thresholds,
                             density: density,
                             priceWidth: priceWidth, periodWidth: periodWidth,
                             ddWidth: ddWidth, targetWidth: targetWidth,
                             liqWidth: liqWidth, entryWidth: entryWidth)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .glassEffect(.regular.tint(tint(for: row)).interactive(), in: .rect(cornerRadius: 16))
                    .contentShape(.rect(cornerRadius: 16))
                    .onTapGesture { onOpen(row) }
                    .contextMenu {
                        Button("Подробнее") { onOpen(row) }
                        Button("Изменить…") { onEdit(row) }
                        Button("Купил…") { onBuy(row) }
                        Divider()
                        Button("Удалить…", role: .destructive) { onDelete(row) }
                    }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
    }

    /// Тон плитки по направлению тренда за выбранный период.
    private func tint(for row: StockRow) -> Color? {
        guard let change = period.value(row.snap) else { return nil }
        return Palette.trend(change).opacity(0.16)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Бумага").frame(maxWidth: .infinity, alignment: .leading)
            Text("Вход").frame(width: entryWidth, alignment: .center)
                .hoverTip("Светофор входа: зелёный — можно рассматривать, жёлтый — лучше подождать, красный — сейчас не покупать. Это технические условия, а не рекомендация.")
            Text("Цена").frame(width: priceWidth, alignment: .trailing)
                .hoverTip(ParamGuide.tip(.price, thresholds))
            Text(period.columnTitle).frame(width: periodWidth, alignment: .trailing)
                .hoverTip("Изменение цены за выбранный период: D — день, W — неделя, M — месяц, Y — год, ∞ — всё время.")
            if density.showsDrawdown {
                Text("От макс.").frame(width: ddWidth, alignment: .trailing)
                    .hoverTip(ParamGuide.tip(.drawdown, thresholds))
            }
            if density.showsTarget {
                Text("Цель").frame(width: targetWidth, alignment: .trailing)
                    .hoverTip(ParamGuide.tip(.target, thresholds))
            }
            Text("Ликвидность").frame(width: liqWidth, alignment: .trailing)
                .hoverTip(ParamGuide.tip(.liquidity, thresholds))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.bottom, 2)
    }
}

private struct WatchlistRow: View {
    let row: StockRow
    let period: TrendPeriod
    let thresholds: Thresholds
    let density: TableDensity
    let priceWidth: CGFloat
    let periodWidth: CGFloat
    let ddWidth: CGFloat
    let targetWidth: CGFloat
    let liqWidth: CGFloat
    let entryWidth: CGFloat

    private var change: Double? {
        period == .day ? row.liveDayChg : period.value(row.snap)
    }
    private var liquidity: Liquidity? { row.snap?.liquidity }
    private var advice: EntryAdvice {
        EntryAdvice.evaluate(item: row.item, snap: row.snap, thresholds: thresholds)
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                TickerLogo(item: row.item, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(row.item.ticker)
                            .font(.callout.weight(.semibold))
                            .monospaced()
                        ForEach(Array(row.signals.prefix(3))) { s in
                            KindDot(kind: s.kind, size: 7)
                        }
                    }
                    Text(row.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            EntryBadge(advice: advice, compact: true)
                .frame(width: entryWidth, alignment: .center)

            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.num(row.livePrice ?? row.displayPrice))
                    .font(.callout)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(row.currency ?? "")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: priceWidth, alignment: .trailing)

            HStack(spacing: 4) {
                if let change {
                    Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption2.weight(.bold))
                }
                Text(Fmt.pct(change))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(Palette.trend(change))
            .frame(width: periodWidth, alignment: .trailing)
            .help("Изменение цены \(period.columnTitle)")

            if density.showsDrawdown {
                Text(Fmt.pct(row.snap?.drawdown, 0))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: ddWidth, alignment: .trailing)
                    .help("Просадка от 52-недельного максимума")
            }

            if density.showsTarget {
                Group {
                    if let target = row.item.targetPrice {
                        Text("→ \(Fmt.num(target))")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("—").foregroundStyle(.secondary.opacity(0.5))
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .frame(width: targetWidth, alignment: .trailing)
                .help("Ваша целевая цена входа")
            }

            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(liqColor)
                        .frame(width: 6, height: 6)
                    Text(liquidity?.level.short ?? "—")
                        .font(.caption)
                        .foregroundStyle(liqColor)
                }
                if let t = liquidity?.turnover {
                    Text(Fmt.compactMoney(t, liquidity?.currency) + "/д")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(width: liqWidth, alignment: .trailing)
            .help(liquidityHelp)
        }
    }

    private var liqColor: Color {
        switch liquidity?.level ?? .medium {
        case .high, .medium: .secondary
        case .low: .orange
        case .veryLow: .red
        }
    }

    private var liquidityHelp: String {
        guard let liquidity else { return "Данных об обороте нет" }
        let how = liquidity.kaseClass != nil ? "за последнюю сессию" : "среднее за 20 дней"
        let turnover = liquidity.turnover.map { Fmt.compactMoney($0, liquidity.currency) } ?? "—"
        return "Ликвидность \(liquidity.level.title): оборот \(turnover) \(how). Чем меньше оборот, тем сильнее ваша заявка двигает цену."
    }
}
