import SwiftUI

/// Отдельный раздел «Справка»: условные обозначения, все параметры бумаги
/// и правила, по которым приложение делает выводы.
///
/// Здесь же лежит общая база описаний: карточка бумаги берёт из неё подсказки
/// при наведении, поэтому справочник и подсказки не расходятся.
struct ReferenceView: View {
    @Environment(AppModel.self) private var model

    private var th: Thresholds { model.config.thresholds }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScreenHeader(title: "Справка",
                             subtitle: "Что означает каждая цифра, на что она влияет и по каким правилам появляются сигналы.")

                LegendCard()
                ForEach(ParamGuide.groups(th)) { ReferenceGroupCard(group: $0) }
                TrafficLightCard(thresholds: th)
                ExitCard(thresholds: th)
                SignalsCard(thresholds: th)
                SettingsCard()

                Text("Справка не является инвестиционной рекомендацией: приложение показывает факты и правила, решение принимаете вы.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(28)
        }
    }
}

// MARK: - Модель справки

/// На что влияет параметр. Показывается плашкой рядом с описанием.
enum Impact: String, Hashable {
    case card = "карточка"
    case table = "таблица"
    case entry = "светофор"
    case signal = "сигнал"

    var color: Color {
        switch self {
        case .card, .table: .secondary
        case .entry: .teal
        case .signal: .orange
        }
    }
}

/// Идентификаторы параметров: по ним карточка берёт подсказку из справки.
enum ParamID: String, CaseIterable {
    case price, dayChange, weekChange, monthChange, yearChange, allChange, high52w, drawdown
    case sma50, sma200, aboveSMA200, smaSlope, goldenCross, deathCross, belowSMA200, trend
    case rsi, volumeRatio, volatility
    case liquidity, turnover, deals, kaseClass, tradedDays, exitDays
    case vsMarketMonth, vsMarket3M, benchmark
    case purchasePrice, shares, positionValue, invested, pnl, pnlAbs, dayPnl, portfolioShare, target
    case indices, vix
}

struct Param: Identifiable {
    let id: ParamID
    let name: String
    /// Что это.
    let what: String
    /// Как считается.
    let how: String
    let impacts: [Impact]
}

struct ParamGroup: Identifiable {
    let title: String
    let icon: String
    let params: [Param]
    var id: String { title }
}

struct SignalRule: Identifiable {
    let kind: Kind
    let title: String
    let condition: String
    var id: String { title }
}

struct RuleGroup: Identifiable {
    let area: String
    let rules: [SignalRule]
    var id: String { area }
}

// MARK: - Данные справки

/// Общая база описаний параметров и правил.
enum ParamGuide {
    static func n(_ v: Double) -> String { String(format: "%g", v) }

    static func levels(_ v: [Double]) -> String { v.map(n).joined(separator: " / ") }

    /// Подсказка для карточки: что это, как считается и на что влияет.
    static func tip(_ id: ParamID, _ th: Thresholds) -> String {
        guard let p = groups(th).lazy.flatMap(\.params).first(where: { $0.id == id }) else { return "" }
        var lines = [p.what, "Как считается: \(p.how)"]
        if !p.impacts.isEmpty {
            lines.append("Влияет: " + p.impacts.map(\.rawValue).joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    /// Все параметры бумаги, сгруппированные по смыслу.
    static func groups(_ th: Thresholds) -> [ParamGroup] {
        [
            ParamGroup(title: "Цена и движение", icon: "chart.line.uptrend.xyaxis", params: [
                Param(id: .price,
                      name: "Цена",
                      what: "Для индикаторов — цена закрытия с поправкой на дивиденды и сплиты. В шапке карточки — последняя сделка, она обновляется раз в минуту.",
                      how: "adj close из Yahoo для расчётов; для живой шапки — regularMarketPrice (с задержкой до ~15 минут).",
                      impacts: [.card, .table]),
                Param(id: .dayChange,
                      name: "За день",
                      what: "Отклонение от закрытия предыдущего торгового дня, %. База — вчерашнее закрытие, а не цена покупки. Падение на \(n(th.dayDropPct))% и больше даёт сигнал.",
                      how: "(цена / закрытие прошлого торгового дня − 1) × 100.",
                      impacts: [.card, .table, .signal]),
                Param(id: .weekChange,
                      name: "За неделю",
                      what: "Изменение за 5 торговых сессий. Падение на \(n(th.weekDropPct))% и больше — сигнал для портфеля.",
                      how: "(цена / закрытие 5 сессий назад − 1) × 100.",
                      impacts: [.card, .table, .signal]),
                Param(id: .monthChange,
                      name: "За месяц",
                      what: "Изменение примерно за 22 торговые сессии.",
                      how: "(цена / закрытие ~22 сессии назад − 1) × 100.",
                      impacts: [.card, .table]),
                Param(id: .yearChange,
                      name: "За год",
                      what: "Изменение за 252 сессии; если истории меньше — за всю доступную.",
                      how: "(цена / закрытие 252 сессии назад − 1) × 100.",
                      impacts: [.table]),
                Param(id: .allChange,
                      name: "За всё время",
                      what: "Изменение за всю загруженную историю (до 2 лет).",
                      how: "то же, но от самой старой загруженной цены.",
                      impacts: [.table]),
                Param(id: .high52w,
                      name: "52-нед. максимум",
                      what: "Самая высокая цена закрытия за год. База для просадки.",
                      how: "максимум цены закрытия за последние 252 сессии.",
                      impacts: [.card, .table]),
                Param(id: .drawdown,
                      name: "Просадка",
                      what: "На сколько процентов цена ниже 52-недельного максимума. Это расстояние от вершины, а не ваш убыток. Уровни \(levels(th.drawdownLevels))% дают сигнал; в светофоре удобной считается просадка 10–30%.",
                      how: "(цена / 52-нед. максимум − 1) × 100, поэтому значение всегда ≤ 0.",
                      impacts: [.card, .table, .entry, .signal]),
            ]),

            ParamGroup(title: "Тренд", icon: "chart.xyaxis.line", params: [
                Param(id: .sma50,
                      name: "SMA50",
                      what: "Средняя цена за 50 торговых дней (~2,5 месяца). Показывает среднесрочное направление.",
                      how: "среднее арифметическое цен закрытия за последние 50 сессий.",
                      impacts: [.card, .table, .entry, .signal]),
                Param(id: .sma200,
                      name: "SMA200",
                      what: "Средняя за 200 торговых дней (~10 месяцев). Граница долгосрочного тренда: цена выше — тренд вверх.",
                      how: "среднее арифметическое цен закрытия за последние 200 сессий.",
                      impacts: [.card, .table, .entry, .signal]),
                Param(id: .aboveSMA200,
                      name: "Отклонение от SMA200",
                      what: "На сколько процентов цена выше или ниже SMA200. Больше +\(n(th.overheatAboveSMA200Pct))% считается перегревом.",
                      how: "(цена / SMA200 − 1) × 100.",
                      impacts: [.card, .table, .entry, .signal]),
                Param(id: .smaSlope,
                      name: "Наклон SMA200",
                      what: "Как изменилась средняя за последние 20 торговых дней, %. Плюс — средняя растёт, тренд вверх.",
                      how: "(SMA200 сегодня / SMA200 20 сессий назад − 1) × 100.",
                      impacts: [.card, .entry]),
                Param(id: .goldenCross,
                      name: "«Золотой крест»",
                      what: "SMA50 пересекла SMA200 вверх за последние 5 дней — сигнал разворота вверх.",
                      how: "SMA50 была ниже SMA200 и стала выше за последние 5 сессий.",
                      impacts: [.card, .entry, .signal]),
                Param(id: .deathCross,
                      name: "«Крест смерти»",
                      what: "SMA50 пересекла SMA200 вниз за последние 5 дней.",
                      how: "SMA50 была выше SMA200 и стала ниже за последние 5 сессий.",
                      impacts: [.card, .signal]),
                Param(id: .belowSMA200,
                      name: "Пробой SMA200",
                      what: "Цена ушла ниже SMA200 за последние 5 дней.",
                      how: "цена была выше SMA200 и ушла ниже за последние 5 сессий.",
                      impacts: [.card, .signal]),
                Param(id: .trend,
                      name: "Сводка тренда",
                      what: "Одна фраза: тренд вверх, вниз или смешанный — по положению цены и средних.",
                      how: "сравниваем цену с SMA50 и SMA200 и наклон SMA200 за месяц.",
                      impacts: [.card]),
            ]),

            ParamGroup(title: "Импульс, объём и риск", icon: "waveform.path.ecg", params: [
                Param(id: .rsi,
                      name: "RSI (14)",
                      what: "Индекс силы 0–100: как быстро шла цена последние 2 недели. Выше \(n(th.rsiOverbought)) — перегрев, ниже \(n(th.rsiOversold)) — перепроданность.",
                      how: "RSI(14) по Уайлдеру: отношение среднего роста к среднему падению за 14 сессий в шкале 0–100.",
                      impacts: [.card, .table, .entry, .signal]),
                Param(id: .volumeRatio,
                      name: "Объём к среднему",
                      what: "Объём торгов в день, делённый на средний за 20 дней. \(n(th.volumeSpikeRatio))× и выше — аномалия. Это объём, а не волатильность.",
                      how: "объём последней сессии / средний объём за 20 предыдущих.",
                      impacts: [.card, .table, .entry, .signal]),
                Param(id: .volatility,
                      name: "Волатильность",
                      what: "Годовой размах цены: стандартное отклонение дневных изменений × √252. До 25% — спокойная, 25–40% — умеренная, 40–60% — высокая, выше 60% — очень высокая. Выше \(n(th.volatilityHighPct))% светофор снижает балл; по ней же считаются сигналы «Необычное движение» и «Волатильность выросла».",
                      how: "стандартное отклонение дневных лог-доходностей за год × √252.",
                      impacts: [.card, .entry, .signal]),
            ]),

            ParamGroup(title: "Ликвидность", icon: "water.waves", params: [
                Param(id: .liquidity,
                      name: "Ликвидность",
                      what: "Насколько легко войти и выйти, не двигая цену. Уровень по среднему дневному обороту, у KASE — по официальному классу. Очень низкая блокирует зелёный светофор.",
                      how: "по среднему дневному обороту с порогами для USD и KZT; у KASE — по официальному классу биржи.",
                      impacts: [.card, .table, .entry, .signal]),
                Param(id: .turnover,
                      name: "Оборот за день",
                      what: "Сколько денег проходит в бумаге за сессию: цена × объём. У KASE — за последнюю сессию, у мировых бумаг — среднее за 20 дней.",
                      how: "среднее за 20 сессий от (цена × объём).",
                      impacts: [.card, .entry, .signal]),
                Param(id: .deals,
                      name: "Сделок за сессию",
                      what: "Число сделок; источник отдаёт его только KASE.",
                      how: "число сделок за сессию с сайта KASE.",
                      impacts: [.card]),
                Param(id: .kaseClass,
                      name: "Класс KASE",
                      what: "Официальный класс ликвидности биржи: 1 — высокий, 3 — низкий.",
                      how: "класс ликвидности, который публикует KASE.",
                      impacts: [.card]),
                Param(id: .tradedDays,
                      name: "Дней со сделками",
                      what: "В скольких из последних 20 дней бумага вообще торговалась.",
                      how: "считаем дни из последних 20, где объём был больше нуля.",
                      impacts: [.card]),
                Param(id: .exitDays,
                      name: "Выход из позиции",
                      what: "Стоимость вашей позиции ÷ дневной оборот: за сколько сессий можно продать, не роняя цену.",
                      how: "стоимость позиции / средний дневной оборот.",
                      impacts: [.card]),
            ]),

            ParamGroup(title: "Относительно рынка", icon: "arrow.left.arrow.right", params: [
                Param(id: .vsMarketMonth,
                      name: "К рынку за месяц",
                      what: "Доходность бумаги минус доходность индекса за 22 сессии, в п.п. Плюс — бумага обогнала рынок.",
                      how: "изменение бумаги за 22 сессии минус изменение индекса за те же 22.",
                      impacts: [.card, .table]),
                Param(id: .vsMarket3M,
                      name: "К рынку за 3 месяца",
                      what: "То же за 63 сессии.",
                      how: "изменение бумаги за 63 сессии минус изменение индекса за те же 63.",
                      impacts: [.card, .table]),
                Param(id: .benchmark,
                      name: "Бенчмарк",
                      what: "Индекс, с которым сравниваются бумаги (по умолчанию S&P 500). Его дневное движение объясняет, падает бумага сама или вместе с рынком.",
                      how: "тикер индекса из настроек, по умолчанию ^GSPC.",
                      impacts: [.table, .signal]),
            ]),

            ParamGroup(title: "Портфель", icon: "briefcase", params: [
                Param(id: .purchasePrice,
                      name: "Цена покупки",
                      what: "Ваша средняя цена. От неё считаются прибыль, стоп-лосс и уровни фиксации.",
                      how: "вводится вручную в карточке и хранится в config.json.",
                      impacts: [.card, .table, .signal]),
                Param(id: .shares,
                      name: "Количество",
                      what: "Сколько акций у вас. Задаёт стоимость позиции и её вес в портфеле.",
                      how: "вводится вручную.",
                      impacts: [.card, .table]),
                Param(id: .positionValue,
                      name: "Стоимость позиции",
                      what: "Текущая цена × количество.",
                      how: "цена × количество акций.",
                      impacts: [.card, .table]),
                Param(id: .invested,
                      name: "Вложено",
                      what: "Цена покупки × количество.",
                      how: "средняя цена покупки × количество.",
                      impacts: [.card, .table]),
                Param(id: .pnl,
                      name: "Прибыль / убыток",
                      what: "Разница между стоимостью и вложенным, в деньгах и %. Убыток \(n(th.stopLossPct))% — стоп-лосс; прибыль \(levels(th.profitLevels))% — уровни фиксации.",
                      how: "(цена / цена покупки − 1) × 100.",
                      impacts: [.card, .table, .signal]),
                Param(id: .pnlAbs,
                      name: "Прибыль / убыток в деньгах",
                      what: "Сколько вы заработали или потеряли на позиции.",
                      how: "стоимость позиции − вложено.",
                      impacts: [.card, .table]),
                Param(id: .dayPnl,
                      name: "Позиция за сегодня",
                      what: "На сколько изменилась стоимость позиции за день.",
                      how: "изменение цены за день × количество.",
                      impacts: [.card, .table]),
                Param(id: .portfolioShare,
                      name: "Доля в портфеле",
                      what: "Вес позиции. Больше 40% подсвечивается как риск концентрации.",
                      how: "стоимость позиции / стоимость портфеля × 100.",
                      impacts: [.card, .table]),
                Param(id: .target,
                      name: "Целевая цена",
                      what: "Ваша точка входа или докупки. Достижение даёт сигнал; на вердикт светофора напрямую не влияет.",
                      how: "вводится вручную; сравнивается с текущей ценой.",
                      impacts: [.card, .table, .signal]),
            ]),

            ParamGroup(title: "Рынок", icon: "globe", params: [
                Param(id: .indices,
                      name: "Индексы",
                      what: "S&P 500 и Nasdaq: общее состояние рынка. Падение индекса за день и просадка от максимума дают сигналы.",
                      how: "дневное изменение и просадка от максимума по индексам из настроек.",
                      impacts: [.card, .signal]),
                Param(id: .vix,
                      name: "VIX",
                      what: "«Индекс страха»: ожидаемая волатильность рынка. \(n(th.vixPanic)) и выше — паника, исторически время покупать частями.",
                      how: "цена индекса ^VIX; порог паники задаётся в настройках.",
                      impacts: [.card, .signal]),
            ]),
        ]
    }

    /// Правила сигналов по разделам.
    static func signalGroups(_ th: Thresholds) -> [RuleGroup] {
        let dd = levels(th.drawdownLevels)
        let profit = levels(th.profitLevels)
        let correction = th.marketCorrectionLevels.sorted()
        let bear = correction.last.map(n) ?? "20"
        let corr = correction.first.map(n) ?? "10"

        return [
            RuleGroup(area: "Общие — портфель и «К покупке»", rules: [
                SignalRule(kind: .warn, title: "Падение за день",
                           condition: "≤ −\(n(th.dayDropPct))% от прошлого закрытия. В «К покупке» это 🟢, а при тренде вниз — 🔵."),
                SignalRule(kind: .info, title: "Резкий рост",
                           condition: "≥ +\(n(th.dayJumpPct))% за день."),
                SignalRule(kind: .info, title: "Аномальный объём",
                           condition: "≥ \(n(th.volumeSpikeRatio))× среднего и движение ≥ 3%."),
                SignalRule(kind: .info, title: "Необычное движение",
                           condition: "≥ 3 дневных σ бумаги и ≥ 2%, если фиксированные пороги падения и роста не сработали."),
                SignalRule(kind: .risk, title: "Волатильность выросла",
                           condition: "Месячный разброс ≥ \(n(th.volatilitySpikeRatio))× годового и не ниже 25% годовых."),
            ]),
            RuleGroup(area: "Только портфель", rules: [
                SignalRule(kind: .warn, title: "Падение за неделю",
                           condition: "≤ −\(n(th.weekDropPct))% за 5 сессий."),
                SignalRule(kind: .warn, title: "Цена ниже SMA200",
                           condition: "Пробой вниз за последние 5 дней."),
                SignalRule(kind: .warn, title: "«Крест смерти»",
                           condition: "SMA50 пересекла SMA200 вниз за последние 5 дней."),
                SignalRule(kind: .warn, title: "Просадка \(dd)%",
                           condition: "Уровень достигнут и просадка углубилась ещё на 10 п.п. относительно цены покупки."),
                SignalRule(kind: .risk, title: "Перегрев",
                           condition: "RSI ≥ \(n(th.rsiOverbought)) и цена ≥ +\(n(th.overheatAboveSMA200Pct))% к SMA200."),
                SignalRule(kind: .risk, title: "Сильная перекупленность",
                           condition: "RSI ≥ \(n(th.rsiOverbought + 5)), если «Перегрев» не сработал."),
                SignalRule(kind: .buy, title: "Перепроданность",
                           condition: "RSI ≤ \(n(th.rsiOversold))."),
                SignalRule(kind: .buy, title: "Ваша целевая цена",
                           condition: "Цена ≤ заданной вами."),
                SignalRule(kind: .buy, title: "«Золотой крест»",
                           condition: "SMA50 пересекла SMA200 вверх за последние 5 дней."),
                SignalRule(kind: .buy, title: "Откат к SMA200",
                           condition: "SMA50 выше SMA200 и цена в 0…+3% от SMA200."),
                SignalRule(kind: .warn, title: "Стоп-лосс",
                           condition: "Убыток ≤ −\(n(th.stopLossPct))% от средней цены покупки."),
                SignalRule(kind: .info, title: "Прибыль \(profit)%",
                           condition: "Прибыль достигла уровня от цены покупки."),
                SignalRule(kind: .info, title: "Ликвидность",
                           condition: "Низкая — 🔵, очень низкая — 🔴, с подсказкой про выход из позиции."),
            ]),
            RuleGroup(area: "Только «К покупке»", rules: [
                SignalRule(kind: .buy, title: "Целевая цена",
                           condition: "Цена ≤ заданной вами."),
                SignalRule(kind: .buy, title: "Перепроданность",
                           condition: "RSI ≤ \(n(th.rsiOversold)); при тренде вниз — 🔵."),
                SignalRule(kind: .buy, title: "Просадка \(dd)%",
                           condition: "Уровень достигнут; при тренде вниз — 🔵."),
                SignalRule(kind: .buy, title: "«Золотой крест»",
                           condition: "SMA50 пересекла SMA200 вверх за последние 5 дней."),
                SignalRule(kind: .buy, title: "Откат к SMA200",
                           condition: "SMA50 выше SMA200 и цена в 0…+3% от SMA200."),
                SignalRule(kind: .risk, title: "Перегрев",
                           condition: "RSI ≥ \(n(th.rsiOverbought)) и цена ≥ +\(n(th.overheatAboveSMA200Pct))% к SMA200."),
                SignalRule(kind: .info, title: "Ликвидность",
                           condition: "Низкая — 🔵, очень низкая — 🔴."),
            ]),
            RuleGroup(area: "Рынок", rules: [
                SignalRule(kind: .warn, title: "Рынок падает",
                           condition: "Индекс ≤ −\(n(th.marketDayDropPct))% за день."),
                SignalRule(kind: .buy, title: "Медвежий рынок",
                           condition: "Индекс ≤ −\(bear)% от максимума."),
                SignalRule(kind: .buy, title: "Коррекция",
                           condition: "Индекс ≤ −\(corr)% от максимума."),
                SignalRule(kind: .warn, title: "Индекс ниже SMA200",
                           condition: "Пробой вниз за последние 5 дней."),
                SignalRule(kind: .buy, title: "Паника",
                           condition: "VIX ≥ \(n(th.vixPanic))."),
            ]),
        ]
    }
}

// MARK: - Условные обозначения

private struct LegendCard: View {
    private let adviceDescriptions: [(EntryAdvice.State, String)] = [
        (.go, "Условия входа выполнены: тренд цел, есть точка входа, нет перегрева."),
        (.wait, "Часть условий не выполнена: есть что улучшить до покупки."),
        (.avoid, "Есть жёсткое препятствие: очень низкая ликвидность, устойчивый спад, перегрев или нет удобной точки входа."),
        (.unknown, "Мало истории: нет SMA50, SMA200 или RSI, светофор не построить."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Условные обозначения").font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Kind.allCases, id: \.self) { kind in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(kind.emoji)
                        Text(kind.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(kind.color)
                            .frame(width: 110, alignment: .leading)
                        Text(meaning(kind))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                ForEach(adviceDescriptions, id: \.0) { state, text in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: state.symbol)
                            .foregroundStyle(state.color)
                            .frame(width: 16)
                        Text(state.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(state.color)
                            .frame(width: 150, alignment: .leading)
                        Text(text)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()

            Label("D / W / M / Y / ∞ — день, неделя, месяц, год, всё время: период, за который таблица показывает изменение цены.",
                  systemImage: "calendar")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }

    private func meaning(_ kind: Kind) -> String {
        switch kind {
        case .warn: "Что-то важное ухудшилось: резкое падение, слом тренда, большая просадка, стоп-лосс."
        case .risk: "Бумага перегрета или риск вырос: вероятен откат, докупать на этих уровнях дорого."
        case .buy: "Появилась возможность: цена у вашей цели, перепроданность, скидка или разворот тренда."
        case .info: "Полезный факт без призыва к действию: сильный рост, аномальный объём, достигнутая прибыль."
        }
    }
}

// MARK: - Параметры

private struct ReferenceGroupCard: View {
    let group: ParamGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: group.icon).foregroundStyle(.teal)
                Text(group.title).font(.headline)
            }
            .padding(.bottom, 6)

            ForEach(Array(group.params.enumerated()), id: \.element.id) { index, param in
                if index > 0 { Divider().opacity(0.4) }
                ParamRow(param: param)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }
}

private struct ParamRow: View {
    let param: Param

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(param.name)
                .font(.callout.weight(.semibold))
                .frame(width: 170, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(param.what)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Как считается: \(param.how)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(param.impacts, id: \.self) { impact in
                        Text(impact.rawValue)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(impact.color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(impact.color.opacity(0.14), in: .capsule)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }
}

// MARK: - Светофор

private struct TrafficLightCard: View {
    let thresholds: Thresholds

    private struct Condition: Identifiable {
        let title: String
        let detail: String
        let weight: Int
        let critical: Bool
        var id: String { title }
    }

    private var conditions: [Condition] {
        [
            Condition(title: "Цена выше SMA200", detail: "Тренд не сломан", weight: 15, critical: true),
            Condition(title: "SMA50 выше SMA200", detail: "Среднесрочный тренд сильнее долгого", weight: 15, critical: true),
            Condition(title: "SMA200 растёт", detail: "Наклон за месяц больше +0,2%", weight: 10, critical: true),
            Condition(title: "RSI в зоне отката", detail: "RSI от 30 до 55", weight: 12, critical: false),
            Condition(title: "Цена у SMA200", detail: "Отклонение в пределах ±5%", weight: 8, critical: false),
            Condition(title: "Просадка 10–30%", detail: "Есть скидка от максимума, но не обвал", weight: 5, critical: false),
            Condition(title: "Есть подтверждение", detail: "«Золотой крест» за 5 дней или цена выше SMA50", weight: 10, critical: false),
            Condition(title: "Объём подтверждает рост", detail: "Объём больше 1,2× среднего и день в плюсе", weight: 5, critical: false),
            Condition(title: "Нет перегрева", detail: "RSI ниже \(fmt(thresholds.rsiOverbought)) и цена ниже +\(fmt(thresholds.overheatAboveSMA200Pct))% к SMA200", weight: 10, critical: false),
            Condition(title: "Волатильность под контролем", detail: "Годовой разброс ниже \(fmt(thresholds.volatilityHighPct))%", weight: 10, critical: false),
            Condition(title: "Ликвидность не низкая", detail: "Средняя или высокая", weight: 10, critical: true),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Светофор входа").font(.headline)
            Text("Технические условия покупки, а не рекомендация. У каждого условия свой вес, а балл — доля выполненных весов; сам балл в интерфейсе не показывается, чтобы не создавать ложную точность. Волатильность выше порога не запрещает покупку, а снижает балл: широкий разброс требует другого размера позиции и стопа.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(Array(conditions.enumerated()), id: \.element.id) { index, condition in
                    if index > 0 { Divider().opacity(0.4) }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(condition.weight)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, alignment: .trailing)
                        Text(condition.title).font(.callout)
                        if condition.critical {
                            Text("ключевое")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.teal)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.teal.opacity(0.14), in: .capsule)
                        }
                        Spacer(minLength: 8)
                        Text(condition.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, 7)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 7) {
                rule("Можно рассматривать", "балл ≥ 65, есть подтверждение и выполнены все ключевые условия.")
                rule("Лучше подождать", "балл ≥ 40, либо нет удобной точки входа при балле ≥ 55.")
                rule("Сейчас не покупать", "очень низкая ликвидность, устойчивый спад, перегрев, нет удобной точки входа при балле ниже 55 или балл ниже 40.")
                rule("Мало данных", "нет примерно года истории для SMA50, SMA200 и RSI.")
            }

            Text("Удобная точка входа — это RSI 30–55, или цена в ±5% от SMA200, или просадка 10–30%. Без неё зелёный светофор не загорается даже при высоком балле.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }

    private func rule(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.callout.weight(.semibold))
                .frame(width: 150, alignment: .leading)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fmt(_ v: Double) -> String { String(format: "%g", v) }
}

// MARK: - Светофор выхода

private struct ExitCard: View {
    let thresholds: Thresholds

    private var exitRules: [String] {
        [
            "Стоп-лосс: убыток ≤ −\(fmt(thresholds.stopLossPct))% от средней цены покупки.",
            "Слом тренда: цена и SMA50 ниже SMA200, а сама средняя падает. Состояние держится, пока держится эта картина, а не только неделю после пробоя или «креста смерти».",
            "Просадка углубилась более чем на 20 п.п. относительно цены покупки.",
            "Очень низкая ликвидность: выйти можно только когда найдётся покупатель.",
        ]
    }

    private var trimRules: [String] {
        [
            "Тренд вниз, «крест смерти» или пробой SMA200 — по отдельности, без полного слома.",
            "Просадка углубилась на 10–20 п.п. после покупки.",
            "Перегрев: RSI ≥ \(fmt(thresholds.rsiOverbought)) и цена ≥ +\(fmt(thresholds.overheatAboveSMA200Pct))% к SMA200, либо RSI ≥ \(fmt(thresholds.rsiOverbought + 5)).",
            "Всплеск волатильности: месячный разброс ≥ \(fmt(thresholds.volatilitySpikeRatio))× годового.",
            "Низкая ликвидность: продавать лучше частями и лимитными заявками.",
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Светофор выхода").font(.headline)
            Text("Для бумаг в портфеле. Оценивает риск держать позицию, а не момент покупки: правила не аддитивные — достаточно одного жёсткого признака.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            group(.exit, title: "Выходить — жёсткие признаки", rules: exitRules)
            group(.trim, title: "Сократить — мягкие признаки", rules: trimRules)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: ExitAdvice.State.hold.symbol)
                    .foregroundStyle(ExitAdvice.State.hold.color)
                    .frame(width: 16)
                Text("Держать — ни один признак не сработал: тренд, RSI и ликвидность в норме.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Мало данных — нет SMA50, SMA200 или RSI. Если сработал жёсткий признак, приходит один сводный сигнал «Выход: причина»; мягкие причины отдельных уведомлений не дают. Колонка в таблице включается в настройках, в карточке блок виден всегда.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }

    private func group(_ state: ExitAdvice.State, title: String, rules: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: state.symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(state.color)
            ForEach(rules, id: \.self) { text in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(state.color.opacity(0.5))
                        .frame(width: 4, height: 4)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func fmt(_ v: Double) -> String { String(format: "%g", v) }
}

// MARK: - Сигналы

private struct SignalsCard: View {
    let thresholds: Thresholds

    var body: some View {
        let groups = ParamGuide.signalGroups(thresholds)
        VStack(alignment: .leading, spacing: 14) {
            Text("Сигналы").font(.headline)
            Text("Уведомление приходит один раз — когда условие появляется. Пока оно держится, повтора нет; сигналы о дневных движениях срабатывают не чаще раза в день.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.area.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    ForEach(group.rules) { rule in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Text(rule.kind.emoji)
                            Text(rule.title)
                                .font(.callout.weight(.medium))
                                .frame(width: 170, alignment: .leading)
                            Text(rule.condition)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }
}

// MARK: - Настройки

private struct SettingsCard: View {
    private let sections: [(String, String)] = [
        ("Бумаги: резкие движения", "падение и рост за день, падение за неделю, аномальный объём."),
        ("Бумаги: тренд и оценка", "RSI перекупленности и перепроданности, порог перегрева к SMA200, уровни просадки."),
        ("Бумаги: волатильность", "с какого годового разброса светофор снижает балл и во сколько раз месячный разброс должен превысить годовой для сигнала."),
        ("Портфель: цена покупки", "стоп-лосс и уровни фиксации прибыли."),
        ("Рынок", "падение индекса за день, коррекция и медвежий рынок, порог VIX."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Где менять пороги").font(.headline)
            ForEach(sections, id: \.0) { title, text in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .frame(width: 210, alignment: .leading)
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Словесная шкала «спокойная / умеренная / высокая / очень высокая» (границы 25 / 40 / 60%) задана в коде; на решения влияет порог из настроек.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }
}
