import SwiftUI

/// Портфель в том же виде, что и «К покупке»: строки, общий заголовок и стекло.
/// Набор колонок задаётся в настройках; если выбранных колонок больше, чем влезает,
/// таблица прокручивается по горизонтали, а не сжимает подписи.
struct PortfolioTable: View {
    let rows: [StockRow]
    let period: TrendPeriod
    let thresholds: Thresholds
    /// Доля каждой позиции в портфеле, %.
    let weights: [String: Double]
    /// Что показывать. Настраивается в «Настройках» только для портфеля.
    let columns: Set<PortfolioColumn>
    var onOpen: (StockRow) -> Void
    var onEdit: (StockRow) -> Void
    var onSell: (StockRow) -> Void
    var onDelete: (StockRow) -> Void

    @State private var availableWidth: CGFloat = 0

    private let nameMinWidth: CGFloat = 120
    private let spacing: CGFloat = 10
    private let rowPadding: CGFloat = 32

    /// Колонки в стабильном порядке; `.signals` — не колонка, а значки в имени.
    private var selected: [PortfolioColumn] {
        PortfolioColumn.allCases.filter { $0 != .signals && columns.contains($0) }
    }

    /// Минимальная ширина контента: имя + выбранные колонки + промежутки + отступы строки.
    private var minContentWidth: CGFloat {
        let widths = selected.reduce(0) { $0 + $1.width }
        let gaps = CGFloat(selected.count) * spacing
        return nameMinWidth + widths + gaps + rowPadding
    }

    private var contentWidth: CGFloat { max(minContentWidth, availableWidth) }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(spacing: 8) {
                header
                ForEach(rows) { row in
                    PortfolioRow(row: row, period: period, thresholds: thresholds,
                                 weight: weights[row.id], columns: columns, spacing: spacing)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .glassEffect(.regular.tint(tint(for: row)).interactive(), in: .rect(cornerRadius: 16))
                        .contentShape(.rect(cornerRadius: 16))
                        .onTapGesture { onOpen(row) }
                        .contextMenu {
                            Button("Подробнее") { onOpen(row) }
                            Button("Изменить…") { onEdit(row) }
                            Button(row.section.moveTitle) { onSell(row) }
                            Divider()
                            Button("Удалить…", role: .destructive) { onDelete(row) }
                        }
                }
            }
            .frame(width: contentWidth, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            availableWidth = newWidth
        }
    }

    /// Тон плитки по направлению тренда за выбранный период — как в «К покупке».
    private func tint(for row: StockRow) -> Color? {
        guard let change = period.value(row.snap) else { return nil }
        return Palette.trend(change).opacity(0.16)
    }

    private var header: some View {
        HStack(spacing: spacing) {
            Text("Бумага").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(selected) { column in
                Text(column == .periodChange ? period.columnTitle : column.tableTitle)
                    .frame(width: column.width, alignment: column.alignment)
                    .hoverTip(headerTip(column))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.bottom, 2)
    }

    /// Подсказка к заголовку колонки: описание параметра из общей справки.
    private func headerTip(_ column: PortfolioColumn) -> String {
        switch column {
        case .entry:
            return "Светофор докупки: можно ли сейчас добавлять бумагу. Это технические условия, а не рекомендация."
        case .exit:
            return "Светофор выхода: держать, сократить или выходить. Считается по стоп-лоссу, тренду, просадке и ликвидности."
        case .periodChange:
            return "Изменение цены за выбранный период: D — день, W — неделя, M — месяц, Y — год, ∞ — всё время."
        case .signals:
            return "Значки активных сигналов по бумаге."
        default:
            return column.paramID.map { ParamGuide.tip($0, thresholds) } ?? column.title
        }
    }
}

private struct PortfolioRow: View {
    let row: StockRow
    let period: TrendPeriod
    let thresholds: Thresholds
    /// Доля позиции в портфеле, %.
    let weight: Double?
    let columns: Set<PortfolioColumn>
    let spacing: CGFloat

    private var selected: [PortfolioColumn] {
        PortfolioColumn.allCases.filter { $0 != .signals && columns.contains($0) }
    }
    private var change: Double? {
        period == .day ? row.liveDayChg : period.value(row.snap)
    }
    private var advice: EntryAdvice {
        EntryAdvice.evaluate(item: row.item, snap: row.snap, thresholds: thresholds)
    }
    private var pnlColor: Color {
        row.livePnl == nil ? .secondary : Palette.trend(row.livePnl)
    }
    private var shareColor: Color {
        (weight ?? 0) > 40 ? Kind.risk.color : .secondary
    }
    private var purchasePriceText: String {
        if let p = row.displayAvgPrice { return Fmt.num(p) }
        guard let a = row.item.avgPrice, a > 0 else { return "—" }
        let currency = row.item.purchaseCurrency ?? row.quoteCurrency
        return Fmt.num(a) + (currency.map { " \($0)" } ?? "")
    }
    private var liquidity: Liquidity? { row.snap?.liquidity }
    private var signalKinds: [Kind] {
        Array(Set(row.signals.map(\.kind))).sorted { $0.order < $1.order }
    }

    var body: some View {
        HStack(spacing: spacing) {
            nameCell
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(selected) { column in
                cell(column)
                    .frame(width: column.width, alignment: column.alignment)
            }
        }
    }

    private var nameCell: some View {
        HStack(spacing: 10) {
            TickerLogo(item: row.item, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.item.ticker)
                        .font(.callout.weight(.semibold))
                        .monospaced()
                        .lineLimit(1)
                    if columns.contains(.signals) {
                        ForEach(signalKinds, id: \.self) { kind in
                            Image(systemName: kind.symbol)
                                .font(.caption2)
                                .foregroundStyle(kind.color)
                                .help(kind.title)
                        }
                    }
                }
                Text(row.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    @ViewBuilder
    private func cell(_ column: PortfolioColumn) -> some View {
        switch column {
        case .entry:
            EntryBadge(advice: advice, compact: true, label: "Докупка")
        case .exit:
            ExitBadge(advice: row.exitAdvice, compact: true, label: "Выход")
        case .price:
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
        case .purchase:
            VStack(alignment: .trailing, spacing: 2) {
                Text(purchasePriceText)
                    .font(.callout)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("за акцию")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .help("Средняя цена покупки одной акции")
        case .dayChange:
            changeView(row.liveDayChg, help: "Изменение за день")
        case .periodChange:
            changeView(change, help: "Изменение цены \(period.columnTitle)")
        case .value:
            Text(row.livePositionValue.map { Fmt.money($0, row.currency) } ?? "—")
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .help("Текущая стоимость всей позиции: цена × количество акций")
        case .shares:
            Text(Fmt.shares(row.item.shares))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .help("Количество акций в позиции")
        case .pnl:
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.pct(row.livePnl, 1))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(Fmt.money(row.livePnlAbs, row.currency, signed: true))
                    .font(.caption2)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(pnlColor)
            .help(row.livePnl == nil ? "Укажите среднюю цену покупки" : "Прибыль/убыток от средней цены покупки")
        case .todayPnl:
            Text(Fmt.money(row.liveDayAbsPosition, row.currency, signed: true))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(Palette.trend(row.liveDayAbsPosition))
                .help("Изменение стоимости позиции за сегодня")
        case .share:
            Text(weight.map { Fmt.num($0, 0) + "%" } ?? "—")
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(shareColor)
                .help("Доля позиции в портфеле. Больше 40% — риск концентрации.")
        case .cost:
            Text(row.costValue.map { Fmt.money($0, row.currency) } ?? "—")
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .help("Сколько вложено: средняя цена покупки × количество акций")
        case .drawdown:
            Text(Fmt.pct(row.liveDrawdown, 0))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .help("Просадка от 52-недельного максимума")
        case .high52w:
            Text(Fmt.num(row.snap?.high52w))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .help("Максимум за 52 недели")
        case .rsi:
            RSIValue(value: row.snap?.rsi,
                     overbought: thresholds.rsiOverbought,
                     oversold: thresholds.rsiOversold,
                     font: .callout.weight(.medium))
        case .aboveSMA200:
            Text(Fmt.pct(row.snap?.aboveSMA200, 0))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(Palette.trend(row.snap?.aboveSMA200))
                .help("Насколько цена выше или ниже SMA200")
        case .vsMarket:
            Text(Fmt.pct(row.vsMarketMonth, 0))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(Palette.trend(row.vsMarketMonth))
                .help("Насколько бумага обогнала индекс за месяц")
        case .vsMarket3M:
            Text(Fmt.pct(row.vsMarket3M, 0))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(Palette.trend(row.vsMarket3M))
                .help("Насколько бумага обогнала индекс за 3 месяца")
        case .volumeRatio:
            Text(row.snap?.volRatio.map { String(format: "×%.1f", $0) } ?? "—")
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .help("Объём последнего дня к среднему за 20 дней")
        case .target:
            Group {
                if let target = row.item.targetPrice {
                    Text(Fmt.num(target)).foregroundStyle(.secondary)
                } else {
                    Text("—").foregroundStyle(.secondary.opacity(0.5))
                }
            }
            .font(.caption)
            .monospacedDigit()
            .help("Ваша целевая цена входа")
        case .liquidity:
            liquidityCell
        case .signals:
            EmptyView()
        }
    }

    private func changeView(_ value: Double?, help: String) -> some View {
        HStack(spacing: 3) {
            if let value {
                Image(systemName: value >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption2.weight(.bold))
            }
            Text(Fmt.pct(value))
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(Palette.trend(value))
        .help(help)
    }

    private var liquidityCell: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 4) {
                Circle()
                    .fill(liquidityColor)
                    .frame(width: 5, height: 5)
                Text(liquidity?.level.short ?? "—")
                    .font(.caption)
                    .foregroundStyle(liquidityColor)
                    .lineLimit(1)
            }
            if let t = liquidity?.turnover {
                Text(Fmt.compactMoney(t, liquidity?.currency) + "/д")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .help(liquidityHelp)
    }

    private var liquidityColor: Color {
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

private extension PortfolioColumn {
    /// Какой параметр описывать в подсказке к колонке.
    var paramID: ParamID? {
        switch self {
        case .price: .price
        case .purchase: .purchasePrice
        case .dayChange: .dayChange
        case .value: .positionValue
        case .shares: .shares
        case .pnl: .pnl
        case .todayPnl: .dayPnl
        case .share: .portfolioShare
        case .cost: .invested
        case .drawdown: .drawdown
        case .high52w: .high52w
        case .rsi: .rsi
        case .aboveSMA200: .aboveSMA200
        case .vsMarket: .vsMarketMonth
        case .vsMarket3M: .vsMarket3M
        case .volumeRatio: .volumeRatio
        case .target: .target
        case .liquidity: .liquidity
        case .entry, .exit, .periodChange, .signals: nil
        }
    }

    var width: CGFloat {
        switch self {
        case .entry: 100
        case .exit: 100
        case .price: 90
        case .purchase: 85
        case .dayChange: 80
        case .periodChange: 80
        case .value: 90
        case .shares: 55
        case .pnl: 85
        case .todayPnl: 90
        case .share: 55
        case .cost: 90
        case .drawdown: 65
        case .high52w: 80
        case .rsi: 50
        case .aboveSMA200: 75
        case .vsMarket: 75
        case .vsMarket3M: 75
        case .volumeRatio: 70
        case .target: 70
        case .liquidity: 100
        case .signals: 0
        }
    }

    var alignment: Alignment {
        (self == .entry || self == .exit) ? .center : .trailing
    }
}
