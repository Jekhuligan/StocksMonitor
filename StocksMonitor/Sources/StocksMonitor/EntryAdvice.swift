import SwiftUI

/// Светофор входа: технические условия покупки, а не рекомендация.
///
/// Идея консервативная: сначала проверяем, что тренд не сломан, затем — есть ли
/// удобная точка входа (откат, а не погоня за ценой), затем — подтверждение.
/// Общий балл не показывается: важнее список условий и главное препятствие.
struct EntryAdvice {
    enum State: Int, Comparable {
        case unknown = 0, avoid, wait, go

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        var title: String {
            switch self {
            case .go: "Можно рассматривать"
            case .wait: "Лучше подождать"
            case .avoid: "Сейчас не покупать"
            case .unknown: "Мало данных"
            }
        }

        /// Короткая подпись для карточки и таблицы.
        var short: String {
            switch self {
            case .go: "можно"
            case .wait: "ждать"
            case .avoid: "не сейчас"
            case .unknown: "—"
            }
        }

        var symbol: String {
            switch self {
            case .go: "checkmark.circle.fill"
            case .wait: "clock.badge.exclamationmark"
            case .avoid: "xmark.octagon.fill"
            case .unknown: "questionmark.circle"
            }
        }

        var color: Color {
            switch self {
            case .go: Palette.up
            case .wait: Kind.risk.color
            case .avoid: Palette.down
            case .unknown: .secondary
            }
        }
    }

    struct Check: Identifiable {
        let id: String
        let title: String
        let detail: String
        let passed: Bool
        /// Сколько баллов даёт выполненное условие. 0 — данных нет, условие пропущено.
        let weight: Int
        /// Ключевое условие: его провал важнее для вывода.
        let critical: Bool
        var skipped = false
    }

    let state: State
    /// Внутренний балл 0…100. В интерфейсе не показываем, чтобы не создавать ложную точность.
    let score: Int
    let checks: [Check]
    /// Главное, что мешает покупке; nil — условия выполнены.
    let blocker: String?
    /// Ваша целевая цена достигнута (на статус не влияет, но полезно видеть).
    let targetReached: Bool

    /// Условия, по которым есть данные.
    var active: [Check] { checks.filter { !$0.skipped } }
    var passed: Int { active.filter { $0.passed }.count }

    var summary: String {
        guard state != .unknown else { return "мало данных" }
        var s = "выполнено \(passed) из \(active.count) условий"
        if let blocker { s += ". " + blocker }
        return s
    }
}

extension EntryAdvice {
    static func evaluate(item: StockItem, snap: Snapshot?, thresholds th: Thresholds) -> EntryAdvice {
        guard let s = snap,
              let s50 = s.sma50,
              let s200 = s.sma200,
              let rsi = s.rsi else {
            return EntryAdvice(
                state: .unknown,
                score: 0,
                checks: [],
                blocker: "Нужна история примерно за год: без SMA50, SMA200 и RSI светофор не построить.",
                targetReached: false
            )
        }

        let above200 = s.aboveSMA200 ?? 0
        let hot = rsi >= th.rsiOverbought
        let overheated = hot && above200 >= th.overheatAboveSMA200Pct
        // Ликвидность неизвестна (источник не отдаёт объём) — условие пропускаем, а не считаем средней.
        let liqKnown = s.liquidity != nil
        let liquid = s.liquidity?.level ?? .medium
        let targetReached = item.targetPrice.map { s.price <= $0 } ?? false

        let trendUp = s.price > s200
        let mediumUp = s50 > s200
        let slopeKnown = s.sma200Slope
        let slope = slopeKnown ?? 0
        let slopeUp = slope > 0.2

        let rsiZone = rsi >= 30 && rsi <= 55
        let near200 = abs(above200) <= 5
        let ddZone = s.drawdown <= -10 && s.drawdown >= -30
        let entryPoint = rsiZone || near200 || ddZone

        let confirmed = s.goldenCrossRecent || s.price > s50
        let volumeUp = (s.volRatio ?? 0) > 1.2 && s.dayChg > 0
        let notHot = !hot && above200 < th.overheatAboveSMA200Pct
        let liquidOk = liquid >= .medium
        // Волатильность — не запрет, а скидка к баллу: широкий разброс цены
        // означает, что стопы и размер позиции должны быть другими.
        let volKnown = s.volatility != nil
        let volOk = (s.volatility ?? 0) < th.volatilityHighPct

        var checks: [Check] = []
        checks.append(.init(
            id: "above200",
            title: "Цена выше SMA200",
            detail: "\(Fmt.num(s.price)) против \(Fmt.num(s200))",
            passed: trendUp, weight: 15, critical: true
        ))
        checks.append(.init(
            id: "sma50",
            title: "SMA50 выше SMA200",
            detail: "\(Fmt.num(s50)) против \(Fmt.num(s200))",
            passed: mediumUp, weight: 15, critical: true
        ))
        checks.append(.init(
            id: "slope",
            title: "SMA200 растёт",
            detail: slopeKnown.map { "Наклон за месяц \(Fmt.pct($0, 1))" }
                ?? "Пока мало истории для наклона SMA200",
            passed: slopeUp, weight: slopeKnown == nil ? 0 : 10, critical: true,
            skipped: slopeKnown == nil
        ))
        checks.append(.init(
            id: "rsi",
            title: "RSI в зоне отката (30–55)",
            detail: "RSI \(Fmt.num(rsi, 0)) — \(rsiZone ? "есть запас для входа" : (rsi > 55 ? "бумага не на откате" : "сильная перепроданность"))",
            passed: rsiZone, weight: 12, critical: false
        ))
        checks.append(.init(
            id: "near200",
            title: "Цена у SMA200 (±5%)",
            detail: "Отклонение от SMA200 \(Fmt.pct(above200, 1))",
            passed: near200, weight: 8, critical: false
        ))
        checks.append(.init(
            id: "drawdown",
            title: "Просадка 10–30%",
            detail: "От 52-нед. максимума \(Fmt.pct(s.drawdown, 0))",
            passed: ddZone, weight: 5, critical: false
        ))
        checks.append(.init(
            id: "confirm",
            title: "Есть подтверждение разворота",
            detail: s.goldenCrossRecent
                ? "Недавний «золотой крест»."
                : (s.price > s50 ? "Цена вернулась выше SMA50."
                                  : "Ни золотого креста, ни возврата выше SMA50."),
            passed: confirmed, weight: 10, critical: false
        ))
        checks.append(.init(
            id: "volume",
            title: "Объём подтверждает рост",
            detail: "Объём к среднему \(s.volRatio.map { String(format: "×%.1f", $0) } ?? "—")",
            passed: volumeUp, weight: 5, critical: false
        ))
        checks.append(.init(
            id: "notHot",
            title: "Нет перегрева",
            detail: "RSI \(Fmt.num(rsi, 0)), к SMA200 \(Fmt.pct(above200, 1))",
            passed: notHot, weight: 10, critical: false
        ))
        checks.append(.init(
            id: "volatility",
            title: "Волатильность под контролем",
            detail: volatilityDetail(s, th),
            passed: volOk, weight: volKnown ? 10 : 0, critical: false,
            skipped: !volKnown
        ))
        let turnover = s.liquidity?.turnover.map { Fmt.compactMoney($0, s.liquidity?.currency) + "/д" }
            ?? "нет данных"
        checks.append(.init(
            id: "liquidity",
            title: "Ликвидность не низкая",
            detail: liqKnown ? "\(liquid.title), оборот \(turnover)"
                             : "Источник не сообщает объём торгов — оценить нельзя",
            passed: liquidOk, weight: liqKnown ? 10 : 0, critical: true,
            skipped: !liqKnown
        ))

        let available = checks.reduce(0) { $0 + $1.weight }
        let earned = checks.filter { $0.passed }.reduce(0) { $0 + $1.weight }
        let score = available > 0 ? Int((Double(earned) / Double(available) * 100).rounded()) : 0

        // Жёсткие стоп-факторы: их не перевешивает общий балл.
        let strongDown = !trendUp && !mediumUp && slope < -0.2
        let criticalOk = checks
            .filter { $0.critical && !$0.skipped }
            .allSatisfy { $0.passed }
        let state: State
        let blocker: String?
        if liquid <= .veryLow {
            state = .avoid
            blocker = "Очень низкая ликвидность: войти можно, а выйти — только когда найдётся покупатель."
        } else if strongDown {
            state = .avoid
            blocker = "Тренд вниз: цена ниже SMA200, SMA50 ниже SMA200 и средняя падает. Ждать разворота, а не ловить падающую бумагу."
        } else if overheated {
            state = .avoid
            blocker = "Перегрев: RSI \(Fmt.num(rsi, 0)) и цена на \(Fmt.num(above200, 0))% выше SMA200. Сейчас покупать дорого."
        } else if !entryPoint {
            state = score >= 55 ? .wait : .avoid
            blocker = "Нет удобной точки входа: RSI \(Fmt.num(rsi, 0)), к SMA200 \(Fmt.pct(above200, 1)), просадка \(Fmt.pct(s.drawdown, 0))."
        } else if score >= 65, confirmed, criticalOk {
            state = .go
            blocker = nil
        } else if score >= 40 {
            state = .wait
            blocker = mainBlocker(checks)
        } else {
            state = .avoid
            blocker = mainBlocker(checks)
        }

        return EntryAdvice(state: state, score: score, checks: checks,
                           blocker: blocker, targetReached: targetReached)
    }

    /// Строка про волатильность: число, словесная полоса и порог, если он превышен.
    private static func volatilityDetail(_ s: Snapshot, _ th: Thresholds) -> String {
        guard let v = s.volatility else { return "Пока нет года истории для оценки" }
        let base = "\(Fmt.num(v, 0))% в год — \(s.volatilityBand?.title ?? "нет данных")"
        return v >= th.volatilityHighPct
            ? base + ", порог \(Fmt.num(th.volatilityHighPct, 0))%"
            : base
    }

    private static func mainBlocker(_ checks: [Check]) -> String {
        let failed = checks
            .filter { !$0.passed && !$0.skipped }
            .sorted {
                if $0.critical != $1.critical { return $0.critical && !$1.critical }
                return $0.weight > $1.weight
            }
        guard let worst = failed.first else {
            return "Все условия выполнены, но это не гарантия роста."
        }
        return "\(worst.title): \(worst.detail)."
    }
}

/// Компактный светофор: цвет, иконка и текст, чтобы смысл не держался на одном цвете.
struct EntryBadge: View {
    let advice: EntryAdvice
    var compact = false
    var showsPrefix = false
    var label = "Вход"

    var body: some View {
        let text = compact ? advice.state.short : advice.state.title
        Label(showsPrefix ? "\(label): \(text)" : text,
              systemImage: advice.state.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(advice.state.color)
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 2 : 4)
            .background(advice.state.color.opacity(0.16), in: .capsule)
            .help(help)
    }

    private var help: String {
        guard advice.state != .unknown else {
            return "\(label): мало данных. \(advice.blocker ?? "")"
        }
        return "\(label): \(advice.state.title). Выполнено \(advice.passed) из \(advice.active.count) условий."
            + (advice.blocker.map { " " + $0 } ?? "")
    }
}

/// Подробная плашка «готовность к покупке» с чек-листом и главным препятствием.
struct EntryPanel: View {
    let advice: EntryAdvice
    var title = "Готовность к покупке"
    var label = "Вход"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.headline)
                Spacer()
                EntryBadge(advice: advice, label: label)
            }

            Text(advice.state == .unknown
                 ? "Пока не хватает истории для оценки."
                 : "Технические условия входа, а не рекомендация. Выполнено \(advice.passed) из \(advice.active.count) условий.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let blocker = advice.blocker {
                Label(blocker, systemImage: advice.state.symbol)
                    .font(.callout)
                    .foregroundStyle(advice.state.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if advice.targetReached {
                Label("Ваша целевая цена достигнута", systemImage: "target")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.price)
            }

            if !advice.checks.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(advice.checks) { check in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: check.skipped
                                  ? "minus.circle"
                                  : (check.passed ? "checkmark.circle.fill" : "xmark.circle.fill"))
                                .font(.caption)
                                .foregroundStyle(check.skipped
                                                 ? Color.secondary
                                                 : (check.passed ? Palette.up : Color.secondary))
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(check.title).font(.callout)
                                Text(check.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }

            Text(advice.state == .go
                 ? "Условия выполнены, но это не гарантия роста: следите за новостями и не входите всей суммой сразу."
                 : "Светофор показывает только технику. Причина падения, новости и ваша доля в портфеле могут изменить решение.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(advice.state.color.opacity(0.07)), in: .rect(cornerRadius: 20))
    }
}
