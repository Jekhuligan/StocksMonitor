import SwiftUI

/// Светофор выхода из позиции — зеркало светофора входа, но для держателя.
///
/// Вход отвечает на вопрос «стоит ли покупать», выход — «не пора ли сокращать».
/// Логика не аддитивная: достаточно одного жёсткого признака, поэтому здесь нет
/// баллов и весов, только список причин с уровнем срочности.
struct ExitAdvice {
    enum State: Int, Comparable, CaseIterable {
        case unknown = 0, hold, trim, exit

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        var title: String {
            switch self {
            case .hold: "Держать"
            case .trim: "Сократить"
            case .exit: "Выходить"
            case .unknown: "Мало данных"
            }
        }

        /// Короткая подпись для таблицы и бейджа.
        var short: String {
            switch self {
            case .hold: "держать"
            case .trim: "сократить"
            case .exit: "выходить"
            case .unknown: "—"
            }
        }

        var symbol: String {
            switch self {
            case .hold: "checkmark.shield.fill"
            case .trim: "scissors"
            case .exit: "arrow.down.right.circle.fill"
            case .unknown: "questionmark.circle"
            }
        }

        var color: Color {
            switch self {
            case .hold: Palette.up
            case .trim: Kind.risk.color
            case .exit: Palette.down
            case .unknown: .secondary
            }
        }
    }

    struct Reason: Identifiable {
        enum Severity: Int, Comparable {
            case trim = 0, exit = 1
            static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        }

        let id: String
        let title: String
        let detail: String
        let severity: Severity

        var color: Color {
            severity == .exit ? Palette.down : Kind.risk.color
        }

        var symbol: String {
            severity == .exit ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill"
        }
    }

    let state: State
    /// Сработавшие причины: сначала жёсткие, потом мягкие.
    let reasons: [Reason]
    /// Главная причина — она же попадает в сводный сигнал.
    let main: String?

    var hardReasons: [Reason] { reasons.filter { $0.severity == .exit } }
}

extension ExitAdvice {
    /// `item.avgPrice` должен быть уже в валюте котировки (см. AppModel.inQuoteCurrency).
    /// `sticky` — уже горящие сигналы: состояние «Выходить» и стоп-лосс гаснут
    /// только с запасом, чтобы не мигать у порога.
    static func evaluate(item: StockItem, snap: Snapshot?, thresholds th: Thresholds,
                         sticky: Sticky = .none) -> ExitAdvice {
        guard let s = snap, let s200 = s.sma200, let s50 = s.sma50, let rsi = s.rsi else {
            return ExitAdvice(state: .unknown, reasons: [],
                              main: "Нужна история примерно за год: без SMA50, SMA200 и RSI выход не оценить.")
        }

        let above = s.aboveSMA200 ?? 0
        let slope = s.sma200Slope ?? 0
        let downtrend = s.price < s200 && s50 < s200
        // Слом тренда — это структура: цена и SMA50 ниже SMA200 и сама средняя падает.
        // Раньше требовалось ещё «свежее» подтверждение за 5 сессий, и «Выходить» гасло
        // само через неделю, хотя тренд ломался дальше. Теперь состояние держится, пока
        // держится структура; уже горящее — пока средняя хотя бы не растёт.
        let wasExit = sticky.on(.portfolio, item.ticker, "exit")
        let brokenTrend = downtrend && slope < (wasExit ? 0 : -0.2)

        var exits: [Reason] = []
        var trims: [Reason] = []

        // --- жёсткие признаки: выходить ---

        if let avg = item.avgPrice, avg > 0 {
            let pnl = (s.price / avg - 1) * 100
            let gap = sticky.on(.portfolio, item.ticker, "stop_loss") ? 3.0 : 0
            if pnl <= -th.stopLossPct + gap {
                exits.append(Reason(
                    id: "stop",
                    title: "Стоп-лосс: \(Fmt.pct(pnl, 1)) от цены покупки",
                    detail: "Ваш порог — \(Fmt.num(th.stopLossPct, 0))%. Это предел риска, который вы задали сами: проверьте, не изменилась ли причина покупки.",
                    severity: .exit))
            }
        }

        // Свежие события (пробой, крест смерти, плохая неделя) — пояснение к слому тренда.
        var confirmations: [String] = []
        if s.crossedBelowSMA200Recent { confirmations.append("пробой SMA200") }
        if s.deathCrossRecent { confirmations.append("«крест смерти»") }
        if let w = s.weekChg, w <= -th.weekDropPct { confirmations.append("неделя \(Fmt.pct(w, 0))") }

        if brokenTrend {
            exits.append(Reason(
                id: "trend",
                title: confirmations.isEmpty
                    ? "Слом тренда: средняя падает"
                    : "Слом тренда: \(confirmations.joined(separator: ", "))",
                detail: "Цена ниже SMA200, SMA50 ниже SMA200, средняя падает. Это уже не откат, а смена направления.",
                severity: .exit))
        } else if downtrend {
            trims.append(Reason(
                id: "downtrend",
                title: "Тренд вниз",
                detail: "Цена и SMA50 ниже SMA200. Новых покупок не делаем, за позицией следим внимательнее.",
                severity: .trim))
        } else if s.deathCrossRecent {
            trims.append(Reason(
                id: "death_cross",
                title: "«Крест смерти»",
                detail: "SMA50 пересекла SMA200 вниз за последние 5 сессий.",
                severity: .trim))
        } else if s.crossedBelowSMA200Recent {
            trims.append(Reason(
                id: "below_sma200",
                title: "Пробой SMA200 вниз",
                detail: "Цена ушла ниже 200-дневной средней за последние 5 сессий.",
                severity: .trim))
        }

        // Просадка углубилась уже после покупки.
        if let avg = item.avgPrice, avg > 0, s.high52w > 0 {
            let entryDD = (avg / s.high52w - 1) * 100
            let deeper = entryDD - s.drawdown
            if deeper >= 20 {
                exits.append(Reason(
                    id: "drawdown",
                    title: "Просадка углубилась на \(Fmt.num(deeper, 0)) п.п.",
                    detail: "В ценах покупки это было \(Fmt.pct(entryDD, 0)) от текущего максимума, сейчас \(Fmt.pct(s.drawdown, 0)).",
                    severity: .exit))
            } else if deeper >= 10 {
                trims.append(Reason(
                    id: "drawdown",
                    title: "Просадка углубилась на \(Fmt.num(deeper, 0)) п.п.",
                    detail: "В ценах покупки это было \(Fmt.pct(entryDD, 0)) от максимума, сейчас \(Fmt.pct(s.drawdown, 0)). Пока не критично, но риск вырос.",
                    severity: .trim))
            }
        }

        if let liq = s.liquidity {
            if liq.level == .veryLow {
                exits.append(Reason(
                    id: "liquidity",
                    title: "Очень низкая ликвидность",
                    detail: "Выйти можно только когда найдётся покупатель, часто с потерей в цене. Начинать выходить лучше заранее и частями.",
                    severity: .exit))
            } else if liq.level == .low {
                trims.append(Reason(
                    id: "liquidity_low",
                    title: "Низкая ликвидность",
                    detail: "Оборот небольшой: продавать лучше частями и лимитными заявками.",
                    severity: .trim))
            }
        }

        // --- мягкие признаки: сократить ---

        if rsi >= th.rsiOverbought, above >= th.overheatAboveSMA200Pct {
            trims.append(Reason(
                id: "overheated",
                title: "Перегрев: RSI \(Fmt.num(rsi, 0)), \(Fmt.pct(above, 0)) к SMA200",
                detail: "Вероятен откат. Разумно частично зафиксировать прибыль, а не покупать ещё.",
                severity: .trim))
        } else if rsi >= th.rsiOverbought + 5 {
            trims.append(Reason(
                id: "rsi_high",
                title: "RSI \(Fmt.num(rsi, 0)): сильная перекупленность",
                detail: "Бумага выросла слишком быстро — вероятна коррекция.",
                severity: .trim))
        }

        if let annual = s.volatility, annual > 0,
           let short = TA.volatility(s.closes, window: 20, minReturns: 15),
           short >= annual * th.volatilitySpikeRatio, short >= 25 {
            trims.append(Reason(
                id: "vol_spike",
                title: "Волатильность выросла: \(Fmt.num(short, 0))% против \(Fmt.num(annual, 0))%",
                detail: String(format: "Месячный разброс в %.1f раза выше обычного. В такие периоды сокращают риск, а не добавляют.",
                              short / annual),
                severity: .trim))
        }

        let reasons = exits + trims
        let state: State = !exits.isEmpty ? .exit : (trims.isEmpty ? .hold : .trim)
        return ExitAdvice(state: state, reasons: reasons, main: (exits.first ?? trims.first)?.title)
    }
}

/// Компактный бейдж выхода: цвет, иконка и текст, чтобы смысл не держался на цвете.
struct ExitBadge: View {
    let advice: ExitAdvice?
    var compact = false
    var showsPrefix = false
    var label = "Выход"

    private var state: ExitAdvice.State { advice?.state ?? .unknown }

    var body: some View {
        let text = compact ? state.short : state.title
        Label(showsPrefix ? "\(label): \(text)" : text, systemImage: state.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(state.color)
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 2 : 4)
            .background(state.color.opacity(0.16), in: .capsule)
            .help(help)
    }

    private var help: String {
        guard let advice else { return "Выход: нет данных" }
        switch advice.state {
        case .unknown:
            return "Выход: мало данных. \(advice.main ?? "")"
        case .hold:
            return "Выход: Держать. Причин сокращать или выходить нет."
        case .trim, .exit:
            let list = advice.reasons.map(\.title).joined(separator: "; ")
            return "Выход: \(advice.state.title). \(list)"
        }
    }
}

/// Подробная плашка «выход из позиции» со списком причин.
struct ExitPanel: View {
    let advice: ExitAdvice

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Выход из позиции").font(.headline)
                Spacer()
                ExitBadge(advice: advice)
            }

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !advice.reasons.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(advice.reasons) { reason in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: reason.symbol)
                                .font(.caption)
                                .foregroundStyle(reason.color)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reason.title)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(reason.color)
                                Text(reason.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }

            Text(advice.state == .exit
                 ? "Это технические признаки, а не команда продавать: сначала проверьте, не изменилась ли причина, по которой вы покупали, и новости компании."
                 : "Светофор выхода оценивает риск держать позицию. Он не связан с моментом покупки и не отменяет ваш план.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(advice.state.color.opacity(0.07)), in: .rect(cornerRadius: 20))
    }

    private var subtitle: String {
        switch advice.state {
        case .hold:
            "Причин сокращать или выходить нет: тренд, RSI и ликвидность в норме."
        case .trim:
            "Есть причины сократить риск, но не обязательно продавать всё."
        case .exit:
            "Сработали жёсткие признаки. Разберитесь с причиной до следующей сессии."
        case .unknown:
            advice.main ?? "Пока не хватает истории для оценки."
        }
    }
}
