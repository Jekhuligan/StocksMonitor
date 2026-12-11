import SwiftUI

/// Ликвидность: цифры источника и что они значат на практике.
struct LiquidityBlock: View {
    let liquidity: Liquidity
    /// Стоимость позиции в валюте котировки — чтобы оценить, за сколько сессий можно выйти.
    var positionValue: Double? = nil

    private var color: Color {
        switch liquidity.level {
        case .high, .medium: .secondary
        case .low: .orange
        case .veryLow: .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "water.waves")
                    .foregroundStyle(color)
                Text("Ликвидность: \(liquidity.level.title)")
                    .font(.callout.weight(.medium))
                Spacer()
                if let t = liquidity.turnover {
                    Text(Fmt.compactMoney(t, liquidity.currency) + " / день")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Text(facts)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(why)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let positionLine {
                Text(positionLine)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 14))
    }

    /// Откуда взялись цифры: оборот за сессию, число сделок, класс KASE.
    private var facts: String {
        var parts: [String] = []
        if let t = liquidity.turnover {
            let period = liquidity.kaseClass != nil ? "за последнюю сессию" : "в среднем за день"
            let trades = liquidity.deals.map { ", \($0) сделок" } ?? ""
            parts.append("Оборот \(Fmt.compactMoney(t, liquidity.currency)) \(period)\(trades)")
        }
        if let cls = liquidity.kaseClass {
            let word = cls == 1 ? "высокий" : (cls == 2 ? "средний" : "низкий")
            parts.append("KASE относит бумагу к классу ликвидности \(cls) из 3 — \(word)")
        }
        if let td = liquidity.tradedDays, let tt = liquidity.totalDays {
            parts.append(td == tt ? "сделки были в каждый из \(tt) дней" : "сделки были в \(td) из \(tt) дней")
        }
        guard !parts.isEmpty else { return "Источник не сообщает оборот по этой бумаге." }
        return parts.joined(separator: ". ") + "."
    }

    private var why: String {
        switch liquidity.level {
        case .high:
            "Оборот большой: бумагу можно купить и продать в любой момент, ваша заявка на цену не влияет."
        case .medium:
            "Для обычных частных сумм оборота хватает: вход и выход не должны заметно двигать цену."
        case .low:
            "Оборот небольшой. Крупная заявка сдвинет цену, поэтому входить и выходить лучше частями и лимитными заявками."
        case .veryLow:
            "Бумагу почти не торгуют: купить можно, а продать — только когда найдётся покупатель. Цена может прыгать даже от небольшой сделки."
        }
    }

    /// Сколько сессий займёт выход из позиции при текущем обороте.
    private var positionLine: String? {
        guard let positionValue, positionValue > 0,
              let t = liquidity.turnover, t > 0 else { return nil }
        let days = positionValue / t
        let pos = Fmt.compactMoney(positionValue, liquidity.currency)
        if days < 0.1 {
            return "Ваша позиция \(pos) — \(String(format: "%.1f", days * 100))% дневного оборота: на цену она не влияет."
        }
        if days < 1 {
            return "Ваша позиция \(pos) — \(String(format: "%.0f", days * 100))% дневного оборота: выйти можно за одну сессию."
        }
        return "Ваша позиция \(pos) — \(String(format: "%.1f", days)) дневных оборотов: чтобы выйти, продавать придётся частями несколько сессий."
    }
}

///
/// Строка «вывод» видна всегда, определения — по клику, чтобы не загромождать карточку.
/// Расшифровка индикаторов простыми словами: что такое SMA50/SMA200 и RSI
/// и что они говорят именно про эту бумагу.
struct TrendExplainer: View {
    let snap: Snapshot
    let section: Area
    var currency: String = ""
    @State private var expanded = false

    /// Устойчивое снижение: цена ниже длинной средней и короткая ниже длинной.
    private var downtrend: Bool {
        guard let s200 = snap.sma200, let s50 = snap.sma50 else { return false }
        return snap.price < s200 && s50 < s200
    }

    private var uptrend: Bool {
        guard let s200 = snap.sma200, let s50 = snap.sma50 else { return false }
        return snap.price > s200 && s50 > s200
    }

    private var hasIndicators: Bool { snap.sma200 != nil && snap.sma50 != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "questionmark.circle")
                    Text("Что это значит простыми словами")
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            Text(verdict)
                .font(.callout)
                .foregroundStyle(hasIndicators ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)

            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    if let s200 = snap.sma200 {
                        bullet("SMA200", "средняя цена за 200 торговых дней (~10 месяцев). Сейчас \(Fmt.num(s200)) \(currency): цена \(snap.price > s200 ? "выше" : "ниже") — долгосрочный тренд \(snap.price > s200 ? "вверх" : "вниз").")
                    }
                    if let s50 = snap.sma50, let s200 = snap.sma200 {
                        bullet("SMA50", "средняя за 50 торговых дней (~2,5 месяца). Сейчас \(Fmt.num(s50)) \(currency): она \(s50 > s200 ? "выше" : "ниже") SMA200 — последние месяцы \(s50 > s200 ? "сильнее" : "слабее") долгого тренда.")
                    }
                    if let r = snap.rsi {
                        bullet("RSI (14)", "насколько быстро шла цена последние 2 недели, от 0 до 100. Сейчас \(Fmt.num(r, 0)) — \(rsiWord(r)). Выше 70 движение вверх было слишком быстрым, ниже 30 — слишком быстрым было падение.",
                               tint: Palette.rsi(r))
                    }
                    if let v = snap.volatility {
                        bullet("Волатильность", "\(Fmt.num(v, 0))% в год — \(snap.volatilityBand?.title ?? "обычная"). Это разброс, а не направление: примерно в 2 случаях из 3 цена через год окажется в пределах ±\(Fmt.num(v, 0))% от текущей, если характер движения сохранится.")
                    }
                    bullet("Просадка", "на \(Fmt.num(abs(snap.drawdown), 0))% ниже 52-недельного максимума \(Fmt.num(snap.high52w)) \(currency). Это про расстояние от вершины, а не про то, дорого или дёшево стоит компания.")
                    if section == .portfolio {
                        bullet("Ваша роль", "вы держите бумагу, поэтому просадка от максимума — не ваш убыток. Важнее цена покупки и то, не стала ли хуже сама компания.")
                    }
                    bullet("Как принимать решение", "приложение показывает факты, а не даёт команды. Тренд вниз и низкая цена одновременно — это не «покупать» и не «не покупать», а вопрос: изменилась ли причина падения или это общая волна.")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Один абзац-вывод: главное, что видно по индикаторам.
    private var verdict: String {
        guard hasIndicators else {
            return "Индикаторов пока нет: у бумаги слишком короткая история торгов. Видны только цена и дневное изменение."
        }
        let dd = Fmt.num(abs(snap.drawdown), 0)
        if downtrend {
            return "Тренд вниз: цена ниже средней за 200 дней, и средняя за 50 дней тоже ниже. Просадка \(dd)% от максимума — это не «скидка», пока падение продолжается."
        }
        if uptrend {
            return "Тренд вверх: цена выше средней за 200 дней, короткая средняя тоже выше. Просадка \(dd)% от максимума — скорее откат внутри роста, чем разворот."
        }
        return "Смешанная картина: средние не выстроены в одну сторону. Тренд ещё не определился — сильных выводов из него не сделать."
    }

    private func rsiWord(_ r: Double) -> String {
        if r >= 70 { return "перегрето, рост был слишком быстрым" }
        if r <= 30 { return "перепродано, падение было слишком быстрым" }
        return "нейтрально"
    }

    private func bullet(_ title: String, _ text: String, tint: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(tint == .secondary ? Color.secondary.opacity(0.45) : tint)
                .frame(width: 4, height: 4)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
            (Text(title).fontWeight(.semibold).foregroundStyle(tint)
             + Text(" — \(text)").foregroundStyle(.secondary))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
