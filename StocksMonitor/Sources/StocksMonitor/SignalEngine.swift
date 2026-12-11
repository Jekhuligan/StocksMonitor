import Foundation

/// Какие сигналы уже горят (отправлены и ещё не сняты) — для гистерезиса.
///
/// Сигнал включается по основному порогу, а гаснет только когда значение отойдёт
/// от порога с запасом. Без этого RSI 29,8 → 30,1 → 29,9 (последний дневной бар
/// меняется внутри дня) давал бы новое уведомление почти на каждой проверке.
struct Sticky {
    let keys: Set<String>
    static let none = Sticky(keys: [])

    func on(_ section: Area, _ ticker: String, _ rule: String) -> Bool {
        keys.contains("\(section.rawValue)|\(ticker)|\(rule)")
    }
}

/// Правила сигналов.
///
/// У каждого сигнала уникальный `key`. Уведомление отправляется только когда сигнал
/// *появляется*: пока условие держится, повторов нет. Сигналы о дневных движениях
/// содержат дату в ключе, поэтому срабатывают не чаще раза в день.
enum SignalEngine {
    private struct Builder {
        let section: Area
        let ticker: String
        let name: String
        let sticky: Sticky
        var out: [Signal] = []

        /// Сигнал с этим правилом уже горит.
        func was(_ rule: String) -> Bool { sticky.on(section, ticker, rule) }

        /// Уровень «лестницы» (просадка 20/30/40, прибыль 50/100), на котором сигнал уже горит.
        func held(_ prefix: String, _ levels: [Double]) -> Double? {
            levels.first { was(prefix + SignalEngine.n0($0)) }
        }

        mutating func add(_ rule: String, _ kind: Kind, _ title: String, _ text: String) {
            out.append(Signal(key: "\(section.rawValue)|\(ticker)|\(rule)", section: section,
                              ticker: ticker, name: name, kind: kind, title: title, text: text))
        }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    private static func deepest(_ levels: [Double], _ value: Double) -> Double? {
        levels.filter { value >= $0 }.max()
    }

    /// Ступень лестницы с гистерезисом: уже горящая ступень держится, пока значение
    /// не отступит от неё больше чем на `gap`. Углубление сразу даёт следующую ступень,
    /// а небольшой откат назад (31% → 29%) не присылает уведомление «стало лучше».
    private static func stickyLevel(_ levels: [Double], _ value: Double, held: Double?, gap: Double) -> Double? {
        let now = deepest(levels, value)
        guard let held, value >= held - gap else { return now }
        return max(now ?? held, held)
    }

    /// Запасы гистерезиса: насколько значение должно отойти от порога, чтобы сигнал погас.
    private enum Gap {
        static let rsi = 5.0            // пункты RSI
        static let drawdown = 3.0       // п.п. просадки
        static let profit = 5.0         // п.п. прибыли
        static let stopLoss = 3.0       // п.п. убытка
        static let week = 2.0           // п.п. недельного изменения
        static let target = 0.02        // доля целевой цены
        static let market = 2.0         // п.п. просадки индекса
        static let vix = 3.0            // пункты VIX
    }

    private static func n0(_ v: Double) -> String { String(format: "%.0f", v) }
    private static func p(_ v: Double?) -> String { Fmt.pct(v) }

    /// Устойчивое снижение: цена ниже 200-дневной средней и короткая средняя ниже длинной.
    /// В таком состоянии «цена ниже максимума» — не скидка, а продолжающееся падение,
    /// поэтому такие факты не подсвечиваются как возможность.
    static func downtrend(_ s: Snapshot) -> Bool {
        guard let s200 = s.sma200, let s50 = s.sma50 else { return false }
        return s.price < s200 && s50 < s200
    }

    /// Цифры, из которых сложилась оценка ликвидности.
    private static func liquidityFacts(_ liq: Liquidity) -> String {
        var parts: [String] = []
        if let t = liq.turnover {
            let period = liq.kaseClass != nil ? "за последнюю сессию" : "в среднем за день"
            parts.append("оборот ≈ \(Fmt.compactMoney(t, liq.currency)) \(period)")
        }
        if let d = liq.deals { parts.append("\(d) сделок") }
        if let cls = liq.kaseClass {
            let word = cls == 1 ? "высокий" : (cls == 2 ? "средний" : "низкий")
            parts.append("класс ликвидности KASE \(cls) из 3 — \(word)")
        }
        if let td = liq.tradedDays, let tt = liq.totalDays, td < tt {
            parts.append("были сделки в \(td) из \(tt) дней")
        }
        guard !parts.isEmpty else { return "данных мало." }
        return parts.joined(separator: ", ") + "."
    }

    /// Перегрев: RSI выше порога и цена далеко над SMA200. Уже горящий сигнал
    /// гаснет, только когда оба показателя отступят на запас.
    private static func overheated(_ b: Builder, _ s: Snapshot, _ th: Thresholds) -> Bool {
        guard let r = s.rsi, let hot = s.aboveSMA200 else { return false }
        let gap = b.was("overheated") ? Gap.rsi : 0
        return r >= th.rsiOverbought - gap && hot >= th.overheatAboveSMA200Pct - gap
    }

    /// Откат к SMA200 в растущем тренде: цена в 0…3% над средней.
    /// Уже горящий сигнал держится в полосе −1…5%, чтобы не мигать у границ.
    private static func pullback(_ b: Builder, _ s: Snapshot) -> Bool {
        guard let s50 = s.sma50, let s200 = s.sma200, s50 > s200, let hot = s.aboveSMA200 else { return false }
        return b.was("pullback_sma200") ? (-1...5).contains(hot) : (0...3).contains(hot)
    }

    // MARK: общие правила о резких движениях

    private static func common(_ b: inout Builder, _ s: Snapshot, _ bench: Snapshot?, _ th: Thresholds) {
        let date = dayFormatter.string(from: s.lastDate)

        if s.dayChg <= -th.dayDropPct {
            // База — закрытие предыдущего торгового дня, а не цена покупки.
            let ctx: String
            if let bench {
                if bench.dayChg > 0.2 {
                    ctx = "Рынок за день \(p(bench.dayChg)) — он растёт, значит падает сама бумага. Проверьте новости компании."
                } else if bench.dayChg > s.dayChg / 3 {
                    ctx = "Рынок за день \(p(bench.dayChg)): падает в основном сама бумага. Проверьте новости компании."
                } else {
                    ctx = "Рынок тоже падает (\(p(bench.dayChg))): скорее общая волна."
                }
            } else {
                ctx = "Сравнить с рынком не удалось."
            }
            if b.section == .portfolio {
                b.add("day_drop:\(date)", .warn, "Падение \(p(s.dayChg)) за день",
                      "Разница с закрытием предыдущего дня: \(p(s.dayChg)). Это дневное движение, а не убыток от цены покупки. " + ctx)
            } else if downtrend(s) {
                b.add("day_drop:\(date)", .info, "Подешевела за день \(p(s.dayChg))",
                      "Разница с закрытием предыдущего дня: \(p(s.dayChg)). " + ctx
                      + " Тренд пока вниз, поэтому дневное падение само по себе не повод покупать: сначала должен появиться разворот.")
            } else {
                b.add("day_drop:\(date)", .buy, "Подешевела за день \(p(s.dayChg))",
                      "Разница с закрытием предыдущего дня: \(p(s.dayChg)). " + ctx
                      + " Если с компанией всё в порядке, это повод присмотреться к покупке.")
            }
        }

        if s.dayChg >= th.dayJumpPct {
            b.add("day_jump:\(date)", .info, "Резкий рост \(p(s.dayChg))",
                  "Сильное движение вверх. Часто за ним стоит новость — покупка на таком импульсе обычно обходится дороже, чем спокойный вход.")
        }

        if let vr = s.volRatio, vr >= th.volumeSpikeRatio, abs(s.dayChg) >= 3 {
            b.add("volume:\(date)", .info, String(format: "Аномальный объём ×%.1f", vr),
                  String(format: "Объём торгов в %.1f раза выше обычного при движении %@. Обычно за этим стоят новости.",
                         vr, p(s.dayChg)))
        }

        // Движение, необычное для самой бумаги: сравниваем с её дневным разбросом,
        // а не только с фиксированными 5%. Спокойной бумаге 3% — уже событие,
        // волатильной и 5% — обычный день.
        if let annual = s.volatility, annual > 0 {
            let daily = annual / 252.0.squareRoot()
            let sigmas = abs(s.dayChg) / daily
            let fixedFired = s.dayChg <= -th.dayDropPct || s.dayChg >= th.dayJumpPct
            if !fixedFired, sigmas >= 3, abs(s.dayChg) >= 2 {
                let fact = "Движение за день \(p(s.dayChg)) — \(String(format: "%.1f", sigmas)) дневных σ."
                let why = String(format: "Годовая волатильность бумаги %.0f%%, поэтому такое движение для неё редкость. ", annual)
                    + (s.dayChg < 0
                       ? "Проверьте новости компании: если причина не в ней, это шум."
                       : "Проверьте новости: часто за таким днём стоит событие.")
                b.add("unusual:\(date)", .info,
                      String(format: "Необычное движение: %.1fσ", sigmas),
                      fact + " " + why)
            }

            // Смена режима: последний месяц цена ходит заметно шире, чем год.
            // Не сигналим у спокойных бумаг: там скачок с 15% до 23% — ещё не шторм.
            let spikeHeld = b.was("vol_spike")
            if let short = TA.volatility(s.closes, window: 20, minReturns: 15),
               short >= annual * (th.volatilitySpikeRatio - (spikeHeld ? 0.2 : 0)),
               short >= (spikeHeld ? 22 : 25) {
                b.add("vol_spike", .risk,
                      String(format: "Волатильность выросла: %.0f%% против %.0f%%", short, annual),
                      String(format: "За последний месяц разброс цены %.0f%% в год — в %.1f раза выше обычного (%.0f%%). Обычно так рынок реагирует на неопределённость: новости, отчётность, общий стресс. В такие периоды входят частями и не ставят близкие стопы.",
                             short, short / annual, annual))
            }
        }
    }

    // MARK: портфель

    static func portfolio(_ item: StockItem, name: String, _ s: Snapshot, bench: Snapshot?, _ th: Thresholds,
                          sticky: Sticky = .none) -> [Signal] {
        // Ключ — тикер из списка, а не тикер снимка: у KASE-бумаг история берётся
        // с прокси (KZAP → KAP.IL), и иначе сигналы не находили бы свою бумагу.
        var b = Builder(section: .portfolio, ticker: item.ticker, name: name, sticky: sticky)
        common(&b, s, bench, th)

        if let w = s.weekChg, w <= -th.weekDropPct + (b.was("week_drop") ? Gap.week : 0) {
            b.add("week_drop", .warn, "Падение за неделю \(p(w))",
                  "Устойчивое снижение. Проверьте, не изменилась ли фундаментальная картина.")
        }
        if s.crossedBelowSMA200Recent {
            b.add("below_sma200", .warn, "Цена ушла ниже 200-дневной средней",
                  "Долгосрочный тренд ослаб. Это не повод продавать сразу, но стоит пересмотреть тезис.")
        }
        if s.deathCrossRecent {
            b.add("death_cross", .warn, "«Крест смерти» (SMA50 < SMA200)",
                  "Классический сигнал смены тренда на нисходящий.")
        }
        let ddHeld = b.held("drawdown", th.drawdownLevels)
        if let lvl = stickyLevel(th.drawdownLevels, -s.drawdown, held: ddHeld, gap: Gap.drawdown) {
            // Для держателя просадка от максимума — история, а не его риск: важно, не стало ли
            // ХУЖЕ, чем было на момент покупки. Иначе купленная «на скидке» бумага сразу
            // получает красный сигнал, хотя с ней ничего не случилось.
            let entryDrawdown = item.avgPrice.map { ($0 / s.high52w - 1) * 100 }
            let deepened = entryDrawdown.map { s.drawdown <= $0 - (ddHeld != nil ? 10 - Gap.drawdown : 10) } ?? true
            if deepened {
                b.add("drawdown\(n0(lvl))", .warn, "Просадка \(n0(s.drawdown))% от максимума",
                      "Цена на \(n0(-s.drawdown))% ниже 52-недельного максимума (\(Fmt.num(s.high52w))). "
                      + (entryDrawdown.map { "На момент покупки было \(n0($0))%. " } ?? "")
                      + "Для держателя это риск: если причина в компании — думать о сокращении, если это общая паника — можно докупать частями.")
            }
        }

        let hot = s.aboveSMA200
        if overheated(b, s, th), let r = s.rsi, let hot {
            b.add("overheated", .risk, "Перегрета: RSI \(n0(r)), +\(n0(hot))% к SMA200",
                  "Рост опережает тренд, растёт риск отката. Можно частично зафиксировать прибыль или хотя бы не докупать на этих уровнях.")
        } else if let r = s.rsi, r >= th.rsiOverbought + (b.was("rsi_high") ? 0 : 5) {
            b.add("rsi_high", .risk, "RSI \(n0(r)): сильная перекупленность",
                  "Бумага выросла слишком быстро, вероятна коррекция.")
        }
        if let r = s.rsi, r <= th.rsiOversold + (b.was("oversold") ? Gap.rsi : 0) {
            b.add("oversold", .buy, "Перепродана: RSI \(n0(r))",
                  "Если с компанией всё в порядке и тезис в силе, это возможность докупить на низах.")
        }

        // --- докупка: точки входа для уже имеющейся позиции ---
        if let target = item.targetPrice, target > 0,
           s.price <= target * (1 + (b.was("target") ? Gap.target : 0)) {
            b.add("target", .buy, "Дошла до вашей цены докупки \(Fmt.num(target))",
                  "Сейчас \(Fmt.num(s.price)). Можно докупать частями — но только если причина падения не в самой компании.")
        }
        if s.goldenCrossRecent {
            b.add("golden_cross", .buy, "«Золотой крест» (SMA50 > SMA200)",
                  "Тренд разворачивается вверх. Для держателя это повод добрать бумагу, а не продавать.")
        }
        if pullback(b, s) {
            b.add("pullback_sma200", .buy, "Откат к 200-дневной средней в растущем тренде",
                  "Классическая точка докупки для долгосрочного инвестора: тренд цел, цена вернулась к средней.")
        }

        if let avg = item.avgPrice, avg > 0 {
            let pnl = (s.price / avg - 1) * 100
            if pnl <= -th.stopLossPct + (b.was("stop_loss") ? Gap.stopLoss : 0) {
                // Один и тот же процент стопа значит разное: у спокойной бумаги
                // 10% — это много дневных разбросов, у волатильной — меньше двух.
                let noise = s.volatility.map { v -> String in
                    let daily = v / 252.0.squareRoot()
                    let sigmas = th.stopLossPct / daily
                    return String(format: " При годовой волатильности %.0f%% стоп %.0f%% — это %.1f дневных σ: %@",
                                  v, th.stopLossPct, sigmas,
                                  sigmas < 2
                                  ? "такой стоп будет выбивать обычным шумом, важнее размер позиции."
                                  : "запас есть, но проверьте, не изменилась ли причина падения.")
                } ?? ""
                b.add("stop_loss", .warn, "Убыток \(n0(pnl))% от цены покупки",
                      "Средняя цена \(Fmt.num(avg)), сейчас \(Fmt.num(s.price)). Проверьте, актуальна ли идея покупки." + noise)
            }
            if let lvl = stickyLevel(th.profitLevels, pnl, held: b.held("profit", th.profitLevels), gap: Gap.profit) {
                b.add("profit\(n0(lvl))", .info, "Прибыль +\(n0(pnl))% от цены покупки",
                      "Подумайте о ребалансировке, если позиция стала слишком большой долей портфеля.")
            }
        }

        // Ликвидность важна именно для выхода: чем меньше оборот, тем дольше
        // продавать позицию, не роняя цену своими же заявками.
        if let liq = s.liquidity, liq.level <= .low {
            let position = (item.shares ?? 0) > 0 ? s.price * (item.shares ?? 0) : nil
            let days = position.flatMap { p in liq.turnover.flatMap { $0 > 0 ? p / $0 : nil } }
            let tail: String
            if let days, days >= 0.5 {
                tail = " Ваша позиция ≈ \(String(format: "%.1f", days)) дневного оборота: чтобы выйти, продавать придётся частями несколько сессий."
            } else if let days {
                tail = " Ваша позиция — \(String(format: "%.1f", days * 100))% дневного оборота, на цену она не влияет."
            } else {
                tail = ""
            }
            b.add("liquidity", liq.level == .veryLow ? .warn : .info,
                  "Ликвидность \(liq.level.title)",
                  liquidityFacts(liq) + " Оборот — это сколько денег проходит в бумаге за день. Чем он меньше, тем шире спред и тем сильнее ваша заявка двигает цену." + tail)
        }
        return b.out
    }

    // MARK: выход

    /// Сводный сигнал выхода: одно уведомление «пора выходить», детали — в карточке.
    /// Мягкие причины (сократить) отдельных уведомлений не дают — они уже покрыты
    /// сигналами про перегрев и волатильность.
    static func exit(_ advice: ExitAdvice, name: String, ticker: String) -> [Signal] {
        guard advice.state == .exit else { return [] }
        var b = Builder(section: .portfolio, ticker: ticker, name: name, sticky: .none)
        let list = advice.hardReasons.map(\.title).joined(separator: "; ")
        b.add("exit", .warn, "Пора выходить — \(advice.main ?? "сработали условия")",
              "Сработало: \(list). Это технические признаки, а не команда продавать: проверьте, не изменилась ли причина покупки, и новости компании.")
        return b.out
    }

    // MARK: к покупке

    static func watchlist(_ item: StockItem, name: String, _ s: Snapshot, bench: Snapshot?, _ th: Thresholds,
                          sticky: Sticky = .none) -> [Signal] {
        var b = Builder(section: .watchlist, ticker: item.ticker, name: name, sticky: sticky)
        common(&b, s, bench, th)

        if let target = item.targetPrice, target > 0,
           s.price <= target * (1 + (b.was("target") ? Gap.target : 0)) {
            b.add("target", .buy, "Достигнута целевая цена \(Fmt.num(target))",
                  "Сейчас \(Fmt.num(s.price)). Это ваша точка входа.")
        }
        if let r = s.rsi, r <= th.rsiOversold + (b.was("oversold") ? Gap.rsi : 0) {
            if downtrend(s) {
                b.add("oversold", .info, "RSI \(n0(r)): перепродана, но тренд вниз",
                      "Падение было быстрым, однако тренд ещё не развернулся. Само по себе это не точка входа: дождитесь, пока цена вернётся выше SMA200, или проверьте, не изменилась ли компания.")
            } else {
                b.add("oversold", .buy, "Перепродана: RSI \(n0(r))",
                      "Бумага сильно упала за короткий срок. Часто это хорошая точка входа, если причина не фундаментальная.")
            }
        }
        if let lvl = stickyLevel(th.drawdownLevels, -s.drawdown,
                                 held: b.held("drawdown", th.drawdownLevels), gap: Gap.drawdown) {
            if downtrend(s) {
                b.add("drawdown\(n0(lvl))", .info, "Цена на \(n0(-s.drawdown))% ниже максимума, но тренд вниз",
                      "52-нед. максимум \(Fmt.num(s.high52w)), сейчас \(Fmt.num(s.price)). Пока цена ниже 200-дневной средней, а короткая средняя ниже длинной, это не скидка, а продолжающееся падение: дешевле может стать ещё. Ждать разворота (цена выше SMA200) или убедиться, что причина падения не в самой компании — новости и отчётность.")
            } else {
                b.add("drawdown\(n0(lvl))", .buy, "Цена на \(n0(-s.drawdown))% ниже максимума",
                      "52-нед. максимум \(Fmt.num(s.high52w)), сейчас \(Fmt.num(s.price)). "
                      + "Для входа это скидка — но только если причина падения не в самой компании: "
                      + "иначе дешевле будет и дальше. Посмотрите новости и отчётность.")
            }
        }
        if s.goldenCrossRecent {
            b.add("golden_cross", .buy, "«Золотой крест» (SMA50 > SMA200)", "Начался восходящий тренд.")
        }
        if pullback(b, s) {
            b.add("pullback_sma200", .buy, "Откат к 200-дневной средней в восходящем тренде",
                  "Классическая точка докупки для долгосрочного инвестора.")
        }
        if overheated(b, s, th), let r = s.rsi, let hot = s.aboveSMA200 {
            b.add("overheated", .risk, "Перегрета: RSI \(n0(r)), +\(n0(hot))% к SMA200",
                  "Сейчас покупать дорого. Лучше дождаться отката.")
        }
        if let liq = s.liquidity, liq.level <= .low {
            b.add("liquidity", liq.level == .veryLow ? .warn : .info,
                  "Ликвидность \(liq.level.title)",
                  liquidityFacts(liq) + " "
                  + (liq.level == .veryLow
                     ? "Бумагу почти не покупают и не продают. Войти можно, а выйти — только когда найдётся покупатель, часто с потерей в цене."
                     : "Оборот небольшой: крупная заявка сдвинет цену. Покупать лучше частями и лимитными заявками, а не «по рынку»."))
        }
        return b.out
    }

    // MARK: рынок

    static func market(name: String, _ s: Snapshot, _ th: Thresholds, sticky: Sticky = .none) -> [Signal] {
        var b = Builder(section: .market, ticker: s.ticker, name: name, sticky: sticky)
        let date = dayFormatter.string(from: s.lastDate)

        if s.dayChg <= -th.marketDayDropPct {
            b.add("day_drop:\(date)", .warn, "Рынок падает \(p(s.dayChg))",
                  "Сильный день вниз по всему рынку. Не паникуйте, проверьте портфель.")
        }
        let levels = th.marketCorrectionLevels.sorted()
        if let bear = levels.last, levels.count > 1,
           s.drawdown <= -bear + (b.was("bear\(n0(bear))") ? Gap.market : 0) {
            b.add("bear\(n0(bear))", .buy, "Медвежий рынок: \(n0(s.drawdown))% от максимума",
                  "Исторически лучшие долгосрочные покупки делаются в такие периоды. Хорошее время докупать качественные компании частями.")
        } else if let corr = levels.first,
                  s.drawdown <= -corr + (b.was("correction\(n0(corr))") ? Gap.market : 0) {
            b.add("correction\(n0(corr))", .buy, "Коррекция рынка: \(n0(s.drawdown))% от максимума",
                  "Рынок в коррекции. Можно постепенно докупать бумаги из списка интересных.")
        }
        if s.crossedBelowSMA200Recent {
            b.add("below_sma200", .warn, "Индекс ниже 200-дневной средней",
                  "Рыночный тренд ослаб. Будьте осторожнее с новыми покупками на всю сумму.")
        }
        return b.out
    }

    static func vix(_ s: Snapshot, _ th: Thresholds, sticky: Sticky = .none) -> [Signal] {
        var b = Builder(section: .market, ticker: s.ticker, name: "VIX", sticky: sticky)
        if s.price >= th.vixPanic - (b.was("panic") ? Gap.vix : 0) {
            b.add("panic", .buy, "Паника на рынке: VIX \(n0(s.price))",
                  "Индекс страха высокий. Долгосрочному инвестору такие моменты часто дают лучшие цены. «Покупай, когда другие боятся».")
        }
        return b.out
    }
}
