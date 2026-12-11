import Foundation
import Observation

enum Tab: String, CaseIterable, Identifiable, Hashable {
    case signals = "Сигналы"
    case portfolio = "Мой портфель"
    case watchlist = "К покупке"
    case market = "Рынок"
    case history = "История"
    case help = "Справка"
    case settings = "Настройки"

    var id: Self { self }
    var icon: String {
        switch self {
        case .signals: "bell.badge"
        case .portfolio: "briefcase"
        case .watchlist: "star"
        case .market: "globe"
        case .history: "clock.arrow.circlepath"
        case .help: "book.closed"
        case .settings: "gearshape"
        }
    }
}

struct StockRow: Identifiable {
    let section: Area
    let item: StockItem
    let snap: Snapshot?
    let meta: QuoteMeta?
    let signals: [Signal]
    /// Светофор выхода: только для портфеля.
    var exitAdvice: ExitAdvice? = nil
    /// Живая цена из последнего опроса (пока окно открыто).
    var live: LiveQuote? = nil
    /// Валюта отображения и курсы пересчёта в неё.
    var displayCurrency: String? = nil
    var quoteToDisplay: Double = 1
    var purchaseToDisplay: Double? = 1
    /// Изменение индекса-бенчмарка за те же периоды, %.
    var marketMonth: Double? = nil
    var market3M: Double? = nil

    var id: String { item.ticker }
    var displayName: String { !item.name.isEmpty ? item.name : (meta?.name ?? item.ticker) }
    var priceText: String {
        guard let p = displayPrice else { return "нет данных" }
        return Fmt.money(p, currency)
    }
    /// Валюта, в которой показываем суммы.
    var currency: String? { displayCurrency ?? meta?.currency }
    var quoteCurrency: String? { meta?.currency }
    var hasPosition: Bool { (item.shares ?? 0) > 0 }

    var displayPrice: Double? { snap.map { $0.price * quoteToDisplay } }
    /// Средняя цена покупки одной акции в валюте отображения.
    var displayAvgPrice: Double? {
        guard let a = item.avgPrice, a > 0, let r = purchaseToDisplay else { return nil }
        return a * r
    }
    /// Изменение цены одной акции за день, в валюте отображения.
    var displayDayAbs: Double? { snap.map { $0.dayAbs * quoteToDisplay } }
    /// Стоимость позиции.
    var positionValue: Double? {
        guard let p = displayPrice, let q = item.shares, q > 0 else { return nil }
        return p * q
    }
    /// Сколько вложено (цена покупки × количество), в валюте отображения.
    var costValue: Double? {
        guard let a = item.avgPrice, a > 0, let q = item.shares, q > 0, let r = purchaseToDisplay else { return nil }
        return a * q * r
    }
    /// Прибыль/убыток позиции.
    var pnlAbs: Double? {
        guard let v = positionValue, let c = costValue else { return nil }
        return v - c
    }
    /// Изменение стоимости позиции за день.
    var dayAbsPosition: Double? {
        guard let d = displayDayAbs, let q = item.shares, q > 0 else { return nil }
        return d * q
    }

    var pnl: Double? {
        guard let p = displayPrice, let a = item.avgPrice, a > 0, let r = purchaseToDisplay else { return nil }
        return (p / (a * r) - 1) * 100
    }

    /// Насколько бумага обогнала индекс за месяц / 3 месяца (п.п.).
    /// Положительное — лучше рынка, отрицательное — хуже.
    var vsMarketMonth: Double? {
        guard let own = snap?.change(22), let m = marketMonth else { return nil }
        return own - m
    }

    var vsMarket3M: Double? {
        guard let own = snap?.change(63), let m = market3M else { return nil }
        return own - m
    }

    // MARK: Живые значения (если цена уже обновилась)

    /// Цена в валюте отображения, включая премаркет/послеторги.
    var livePrice: Double? { live.map { $0.shownPrice * quoteToDisplay } }

    var liveDayChg: Double? { live?.shownChg ?? snap?.dayChg }

    var liveDayAbs: Double? {
        guard let live, let prev = live.previousClose else { return displayDayAbs }
        return (live.shownPrice - prev) * quoteToDisplay
    }

    var liveDrawdown: Double? {
        guard let p = livePrice, let high = snap?.high52w, high > 0 else { return snap?.drawdown }
        return min(0, (p / (high * quoteToDisplay) - 1) * 100)
    }

    var livePnl: Double? {
        guard let p = livePrice, let a = displayAvgPrice, a > 0 else { return pnl }
        return (p / a - 1) * 100
    }

    var livePositionValue: Double? {
        guard let p = livePrice, let q = item.shares, q > 0 else { return positionValue }
        return p * q
    }

    var livePnlAbs: Double? {
        guard let v = livePositionValue, let c = costValue else { return pnlAbs }
        return v - c
    }

    var liveDayAbsPosition: Double? {
        guard let d = liveDayAbs, let q = item.shares, q > 0 else { return dayAbsPosition }
        return d * q
    }
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var config: Config { didSet { if config != oldValue { saveConfig() } } }
    private(set) var snapshots: [String: Snapshot] = [:]
    private(set) var metas: [String: QuoteMeta] = [:]
    /// Сколько единиц валюты за 1 USD.
    private(set) var usdRates: [String: Double] = ["USD": 1]
    private(set) var active: [Signal] = []
    private(set) var newKeys: Set<String> = []
    private(set) var errors: [String] = []
    private(set) var lastCheck: Date?
    private(set) var isChecking = false
    private(set) var lastError: String?
    var notificationsDenied = false
    var selectedTab: Tab? = .signals
    /// Бумага, которую нужно открыть подробно (клик по сигналу).
    var focusTicker: String?

    private var state: PersistedState
    var history: [HistoryEntry] { state.history }

    private var loop: Task<Void, Never>?
    private let dir: URL
    private var configURL: URL { dir.appendingPathComponent("config.json") }
    private var stateURL: URL { dir.appendingPathComponent("state.json") }

    private init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StocksMonitor", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cfgURL = dir.appendingPathComponent("config.json")
        let stURL = dir.appendingPathComponent("state.json")
        if let d = try? Data(contentsOf: cfgURL), let c = try? Self.decoder.decode(Config.self, from: d) {
            config = c
        } else {
            config = .starter
        }
        state = (try? Data(contentsOf: stURL)).flatMap { try? Self.decoder.decode(PersistedState.self, from: $0) }
            ?? PersistedState()
        if !FileManager.default.fileExists(atPath: cfgURL.path) { saveConfig() }
    }

    // MARK: - Сохранение

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func saveConfig() {
        if let d = try? Self.encoder.encode(config) { try? d.write(to: configURL, options: .atomic) }
    }
    private func saveState() {
        if let d = try? Self.encoder.encode(state) { try? d.write(to: stateURL, options: .atomic) }
    }

    var dataFolder: URL { dir }

    // MARK: - Расписание

    /// Проверка сразу при запуске, дальше раз в `checkIntervalHours`.
    /// Таймер раз в минуту смотрит, не пора ли, поэтому корректно переживает сон Mac.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isDue { await self.check() }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private var isDue: Bool {
        guard let lastCheck else { return true }
        return Date().timeIntervalSince(lastCheck) >= max(0.25, config.settings.checkIntervalHours) * 3600
    }

    var statusText: String {
        if isChecking { return "Проверяю рынок…" }
        guard let lastCheck else { return "Ещё не проверялось" }
        var s = "Проверено в \(lastCheck.formatted(date: .omitted, time: .shortened)) · сигналов: \(active.count)"
        if !errors.isEmpty { s += " · ошибок данных: \(errors.count)" }
        return s
    }

    // MARK: - Проверка

    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }

        let cfg = config
        let th = cfg.thresholds
        let items: [(Area, StockItem)] = cfg.portfolio.map { (.portfolio, $0) } + cfg.watchlist.map { (.watchlist, $0) }
        var tickers = Set(items.map { Self.historyTicker($0.1) } + cfg.settings.indices.map(\.ticker) + [cfg.settings.benchmark])
        if !cfg.settings.vix.isEmpty { tickers.insert(cfg.settings.vix) }

        var snaps: [String: Snapshot] = [:]
        var newMetas: [String: QuoteMeta] = [:]
        var errs: [String] = []

        // --- KASE: цены в тенге, истории для индикаторов у биржи нет ---
        let kaseItems = items.filter { $0.1.exchange == .kase }
        let kaseCodes = Set(kaseItems.map(\.1.ticker))
        var kaseQuotes: [String: KaseQuote] = [:]
        if !kaseCodes.isEmpty {
            do {
                kaseQuotes = try await KaseClient.fetchQuotes(for: kaseCodes)
                for code in kaseCodes.subtracting(kaseQuotes.keys) {
                    errs.append("\(code): нет такого тикера на KASE")
                }
            } catch {
                errs.append("KASE: \(error.localizedDescription)")
            }
        }
        // тикер Yahoo → код KASE: чтобы не ругаться на отсутствие истории
        let kaseByProxy = kaseItems.reduce(into: [String: String]()) { map, pair in
            map[Self.historyTicker(pair.1)] = pair.1.ticker
        }

        // Параллельная загрузка. Отдельные задачи вместо withTaskGroup:
        // группа задач внутри @MainActor роняла рантайм Swift 6.4 («Pure virtual function called»).
        let tasks = tickers.map { t in (t, Task.detached { try await YahooClient.fetch(t) }) }
        for (t, task) in tasks {
            switch await task.result {
            case .success(let d):
                newMetas[t] = d.meta
                if let s = TA.snapshot(ticker: t, bars: d.bars, currency: d.meta.currency) { snaps[t] = s } else { errs.append("\(t): нет истории торгов") }
            case .failure(let e):
                // цена есть на KASE — отсутствие истории на Yahoo лишь убирает индикаторы
                if let code = kaseByProxy[t], kaseQuotes[code] != nil { break }
                errs.append("\(t): \(e.localizedDescription)")
            }
        }

        // История KASE-бумаг приходит под тикером прокси (GDR на Yahoo) — переносим на код биржи.
        for (_, item) in kaseItems {
            let proxy = Self.historyTicker(item)
            guard proxy != item.ticker, let s = snaps[proxy] else { continue }
            snaps[item.ticker] = s
            newMetas[item.ticker] = newMetas[proxy]
        }

        // Цена и дневное изменение — с биржи, остальное — из истории прокси.
        for (_, item) in kaseItems {
            // Без котировки биржи остаётся только история прокси — в его валюте (обычно USD)
            // и в его масштабе (у GDR несколько акций в бумаге). Цена покупки и целевая цена
            // введены в валюте KASE, сравнивать их нельзя: получился бы «убыток −99%» и ложный
            // сигнал выхода. Считаем это сбоем данных: в интерфейсе остаётся прошлый снимок,
            // отправленные сигналы не сбрасываются.
            guard let q = kaseQuotes[item.ticker] else {
                snaps[item.ticker] = nil
                newMetas[item.ticker] = nil
                continue
            }
            guard let s = snaps[item.ticker] else {
                // истории нет (бумага торгуется только на KASE) — берём цену биржи
                snaps[item.ticker] = TA.snapshot(ticker: item.ticker, quote: q)
                newMetas[item.ticker] = QuoteMeta(currency: q.currency, name: q.name)
                continue
            }
            // нет свежих сделок (неликвид) — оставляем цену с Yahoo, чтобы не врать
            // нет свежих сделок (неликвид): цена прокси — в другой валюте, поэтому
            // берём последнюю цену биржи, а индикаторы — из истории прокси
            if let d = q.date, d < s.lastDate.addingTimeInterval(-7 * 86_400) {
                errs.append("\(item.ticker): на KASE последняя сделка \(d.formatted(date: .abbreviated, time: .omitted))")
            }
            snaps[item.ticker] = s.applying(q)
            newMetas[item.ticker] = QuoteMeta(currency: q.currency, name: newMetas[item.ticker]?.name ?? q.name)
        }

        // --- курсы валют (для пересчёта цены покупки и отображения) ---
        var currencies = Set(newMetas.values.compactMap(\.currency))
        currencies.formUnion(cfg.portfolio.compactMap(\.purchaseCurrency))   // старые конфиги
        if let d = cfg.settings.displayCurrency { currencies.insert(d) }
        let codes = Set(currencies.map { FX.normalize($0).code }).subtracting(["USD"])
        let fxTasks = codes.map { c in (c, Task.detached { try await YahooClient.fetch("USD\(c)=X", range: "5d") }) }
        for (c, task) in fxTasks {
            if let d = try? await task.value, let last = d.bars.last?.close, last > 0 {
                usdRates[c] = last
            } else if usdRates[c] == nil {
                errs.append("Курс USD/\(c) недоступен")
            }
        }

        if snaps.isEmpty && !tickers.isEmpty {
            lastError = "Нет связи с Yahoo Finance"
            errors = errs.sorted()
            lastCheck = Date()   // следующая попытка по расписанию
            return
        }
        lastError = nil

        // --- сигналы ---
        var current: [Signal] = []
        // Сигналы, которые уже горят до этой проверки: для гистерезиса порогов.
        let sticky = Sticky(keys: Set(state.active.keys))
        var checked = Set<String>()   // "section|ticker", по которым есть свежие данные

        for idx in cfg.settings.indices {
            if let s = snaps[idx.ticker], !s.isStale {
                checked.insert("market|\(idx.ticker)")
                current += SignalEngine.market(name: idx.name, s, th, sticky: sticky)
            }
        }
        if let s = snaps[cfg.settings.vix], !s.isStale {
            checked.insert("market|\(s.ticker)")
            current += SignalEngine.vix(s, th, sticky: sticky)
        }
        let bench = snaps[cfg.settings.benchmark]
        for (section, item) in items {
            guard let s = snaps[item.ticker] else { continue }
            if s.isStale {
                errs.append("\(item.ticker): данные устарели (последние за \(s.lastDate.formatted(date: .abbreviated, time: .omitted)))")
                continue
            }
            checked.insert("\(section.rawValue)|\(item.ticker)")
            let name = item.name.isEmpty ? (newMetas[item.ticker]?.name ?? item.ticker) : item.name
            let quote = newMetas[item.ticker]?.currency
            current += section == .portfolio
                ? SignalEngine.portfolio(inQuoteCurrency(item, quote: quote), name: name, s, bench: bench, th, sticky: sticky)
                : SignalEngine.watchlist(item, name: name, s, bench: bench, th, sticky: sticky)
            if section == .portfolio {
                let exit = ExitAdvice.evaluate(item: inQuoteCurrency(item, quote: quote), snap: s,
                                               thresholds: th, sticky: sticky)
                // тикер из списка, а не снимка: у KASE-бумаг снимок несёт тикер прокси
                current += SignalEngine.exit(exit, name: name, ticker: item.ticker)
            }
        }

        // --- новые сигналы / забытые ---
        let now = Date()
        let currentKeys = Set(current.map(\.key))
        let fresh = current.filter { state.active[$0.key] == nil }
        // Помечаем сигнал как отправленный, только если уведомление реально ушло.
        // Если уведомления запрещены, сигналы придут после того, как их разрешат.
        let delivered = fresh.isEmpty ? await Notifier.shared.ensureAuthorized()
                                      : await Notifier.shared.notify(fresh)
        // Вне app-бандла уведомлений нет вовсе — не пугаем пользователя
        // баннером «уведомления запрещены».
        if Notifier.shared.isAvailable { notificationsDenied = !delivered }
        if delivered {
            for s in fresh { state.active[s.key] = now }
            state.history += fresh.map { HistoryEntry(date: now, signal: $0) }
        }
        let configured = Set(items.map { "\($0.0.rawValue)|\($0.1.ticker)" })
        for key in Array(state.active.keys) {
            let parts = key.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { state.active[key] = nil; continue }
            let st = "\(parts[0])|\(parts[1])"
            // убираем только если по бумаге были данные (сбой загрузки ≠ условие исчезло)
            if checked.contains(st) && !currentKeys.contains(key) {
                state.active[key] = nil
            } else if parts[0] != "market" && !configured.contains(st) {
                state.active[key] = nil   // бумагу убрали из списков
            }
        }
        if state.history.count > 500 { state.history.removeFirst(state.history.count - 500) }
        saveState()

        snapshots.merge(snaps) { $1 }
        metas.merge(newMetas) { $1 }
        active = current.sorted { ($0.kind.order, $0.section.rawValue, $0.ticker) < ($1.kind.order, $1.section.rawValue, $1.ticker) }
        newKeys = Set(fresh.map(\.key))
        errors = errs.sorted()
        lastCheck = now

        await loadProfiles(for: items.map(\.1))
    }

    // MARK: - Риск портфеля

    /// Сектор и тип бумаги (акция / фонд) по тикеру Yahoo. Загружаются один раз за запуск.
    private(set) var profiles: [String: TickerProfile] = [:]

    private func loadProfiles(for items: [StockItem]) async {
        let wanted = Set(items.map(Self.historyTicker)).subtracting(profiles.keys)
        let tasks = wanted.map { t in (t, Task.detached { await TickerSearch.profile(for: t) }) }
        for (t, task) in tasks {
            if let p = await task.value { profiles[t] = p }
        }
    }

    /// Позиция для расчёта риска. nil — нет данных или курса к доллару.
    func riskInput(_ item: StockItem) -> RiskEngine.Input? {
        guard let s = snapshots[item.ticker], let toUSD = priceToUSD(item) else { return nil }
        let value = s.price * toUSD * (item.shares ?? 0)
        let profile = profiles[Self.historyTicker(item)]
        return RiskEngine.Input(ticker: item.ticker, valueUSD: value,
                                dates: s.dates, closes: s.closes,
                                sector: profile?.sector, isFund: profile?.isFund ?? false)
    }

    /// Множитель: цена котировки → доллары за одну вашу акцию (с учётом GDR).
    func priceToUSD(_ item: StockItem) -> Double? {
        guard let r = rate(from: metas[item.ticker]?.currency, to: "USD") else { return nil }
        let ratio = (item.quoteRatio ?? 1) > 0 ? (item.quoteRatio ?? 1) : 1
        return r / ratio
    }

    private var marketSeries: (dates: [Date], closes: [Double])? {
        snapshots[config.settings.benchmark].map { ($0.dates, $0.closes) }
    }

    /// Позиции портфеля для расчёта риска и бумаги, которые посчитать не удалось.
    func portfolioRiskInputs() -> (inputs: [RiskEngine.Input], skipped: [String]) {
        var inputs: [RiskEngine.Input] = [], skipped: [String] = []
        for item in config.portfolio where (item.shares ?? 0) > 0 {
            if let i = riskInput(item) { inputs.append(i) } else { skipped.append(item.ticker) }
        }
        return (inputs, skipped)
    }

    func portfolioRisk() -> (report: RiskEngine.Report?, skipped: [String]) {
        let p = portfolioRiskInputs()
        return (RiskEngine.analyze(p.inputs, market: marketSeries), p.skipped)
    }

    /// Доллары → валюта отображения (выбранная или USD).
    var riskCurrency: String {
        guard let d = config.settings.displayCurrency, rate(from: "USD", to: d) != nil else { return "USD" }
        return d
    }
    func fromUSD(_ v: Double) -> Double { v * (rate(from: "USD", to: riskCurrency) ?? 1) }

    // MARK: - Живые цены

    /// Последние цены по бумагам из списков. Обновляются, пока открыто окно.
    private(set) var live: [String: LiveQuote] = [:]
    private var liveTask: Task<Void, Never>?

    func startLivePolling() {
        guard liveTask == nil else { return }
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshLiveQuotes()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func stopLivePolling() {
        liveTask?.cancel()
        liveTask = nil
    }

    /// Один цикл: KASE — одной страницей, мировые бумаги — параллельно.
    func refreshLiveQuotes() async {
        let items = config.portfolio + config.watchlist
        guard !items.isEmpty else { return }
        var fresh: [String: LiveQuote] = [:]

        let kaseItems = items.filter { $0.exchange == .kase }
        if !kaseItems.isEmpty {
            let codes = Set(kaseItems.map(\.ticker))
            if let quotes = try? await KaseClient.fetchQuotes(for: codes) {
                let phase: MarketPhase = KaseClient.isTrading() ? .regular : .closed
                for (code, q) in quotes {
                    fresh[code] = LiveQuote(price: q.price,
                                            previousClose: q.dayChg.map { q.price / (1 + $0 / 100) },
                                            time: q.date ?? Date(),
                                            currency: q.currency,
                                            phase: phase)
                }
            }
        }

        let world = items.filter { $0.exchange == .world }
        let tasks = world.map { item in
            (item.ticker, Task.detached { try await YahooClient.fetchLive(item.ticker) })
        }
        for (ticker, task) in tasks {
            if let q = try? await task.value { fresh[ticker] = q }
        }

        guard !fresh.isEmpty else { return }
        let allowed = Set(items.map(\.ticker))
        live = live.filter { allowed.contains($0.key) }.merging(fresh) { $1 }
    }

    // MARK: - Валюты

    /// Тикер Yahoo, по которому берём историю и считаем индикаторы.
    /// Для KASE это GDR той же компании (если он есть), иначе сам код биржи.
    static func historyTicker(_ item: StockItem) -> String {
        item.exchange == .kase ? (KaseClient.yahooProxy[item.ticker] ?? item.ticker) : item.ticker
    }

    /// Курс пересчёта: сколько `to` за 1 `from`.
    func rate(from: String?, to: String?) -> Double? {
        guard let from, let to else { return nil }
        if from == to { return 1 }
        func perUSD(_ c: String) -> Double? {
            let (code, factor) = FX.normalize(c)
            if code == "USD" { return factor }
            return usdRates[code].map { $0 * factor }
        }
        guard let a = perUSD(from), let b = perUSD(to) else { return nil }
        return b / a
    }

    /// Цена покупки, пересчитанная в валюту котировки (для сигналов стоп-лосса и прибыли).
    private func inQuoteCurrency(_ item: StockItem, quote: String?) -> StockItem {
        guard let avg = item.avgPrice, item.purchaseCurrency != nil || (item.quoteRatio ?? 1) != 1 else { return item }
        let pc = item.purchaseCurrency ?? quote
        var copy = item
        // нет курса → без сигналов по цене покупки
        copy.avgPrice = rate(from: pc, to: quote).map { avg * $0 * (item.quoteRatio ?? 1) }
        return copy
    }

    // MARK: - Списки

    func rows(for section: Area) -> [StockRow] {
        let list = section == .portfolio ? config.portfolio : config.watchlist
        let wanted = config.settings.displayCurrency
        let bench = snapshots[config.settings.benchmark]
        let marketMonth = bench?.change(22)
        let market3M = bench?.change(63)
        return list.map { item in
            let quote = metas[item.ticker]?.currency
            var row = StockRow(section: section, item: item, snap: snapshots[item.ticker], meta: metas[item.ticker],
                               signals: active.filter { $0.section == section && $0.ticker == item.ticker })
            row.marketMonth = marketMonth
            row.market3M = market3M
            // валюта отображения: выбранная, если для неё есть курс, иначе — валюта бумаги
            if let wanted, let r = rate(from: quote, to: wanted) {
                row.displayCurrency = wanted
                row.quoteToDisplay = r
            } else {
                row.displayCurrency = quote
            }
            // цена за одну вашу акцию (у GDR в одной бумаге котировки несколько акций)
            if let ratio = item.quoteRatio, ratio > 0 { row.quoteToDisplay /= ratio }
            row.purchaseToDisplay = rate(from: item.purchaseCurrency ?? quote, to: row.displayCurrency)
            if section == .portfolio {
                row.exitAdvice = ExitAdvice.evaluate(item: inQuoteCurrency(item, quote: quote),
                                                     snap: snapshots[item.ticker],
                                                     thresholds: config.thresholds,
                                                     sticky: Sticky(keys: Set(state.active.keys)))
            }
            row.live = live[item.ticker]
            return row
        }
    }

    func items(_ section: Area) -> [StockItem] {
        section == .portfolio ? config.portfolio : config.watchlist
    }

    func upsert(_ item: StockItem, in section: Area) {
        var list = items(section)
        if let i = list.firstIndex(where: { $0.ticker == item.ticker }) { list[i] = item } else { list.append(item) }
        setItems(list, section)
    }

    func remove(_ tickers: Set<String>, from section: Area) {
        setItems(items(section).filter { !tickers.contains($0.ticker) }, section)
        active.removeAll { $0.section == section && tickers.contains($0.ticker) }
        for ticker in tickers { state.aiAdvice.removeValue(forKey: "\(section.rawValue)|\(ticker)") }
        saveState()
    }

    func move(_ ticker: String, from section: Area) {
        guard let item = items(section).first(where: { $0.ticker == ticker }) else { return }
        let target: Area = section == .portfolio ? .watchlist : .portfolio

        var moved = item
        if target == .watchlist {
            // в «К покупке» бумагу держат не в позиции: продали — цены покупки и количества больше нет
            moved.avgPrice = nil
            moved.shares = nil
            moved.purchaseCurrency = nil
            moved.quoteRatio = nil
        }

        // Перенос не должен повторять уже отправленные сигналы: то же состояние
        // (например, просадка) в другом разделе — не новое событие, а другой взгляд на него.
        let carried = state.active.filter { key, _ in
            let parts = key.split(separator: "|", maxSplits: 2).map(String.init)
            return parts.count == 3 && parts[0] == section.rawValue && parts[1] == ticker
        }
        remove([ticker], from: section)
        for (key, date) in carried {
            let rule = key.split(separator: "|", maxSplits: 2).map(String.init).last ?? ""
            state.active["\(target.rawValue)|\(ticker)|\(rule)"] = date
        }
        upsert(moved, in: target)
        saveState()
        Task { await check() }
    }

    private func setItems(_ list: [StockItem], _ section: Area) {
        if section == .portfolio { config.portfolio = list } else { config.watchlist = list }
    }

    func signals(for section: Area) -> [Signal] { active.filter { $0.section == section } }

    /// Забыть отправленные сигналы, чтобы получить уведомления по всем текущим заново.
    func resetNotified() {
        state.active = [:]
        saveState()
        Task { await check() }
    }

    // MARK: - Заключение AI

    func aiAdvice(for ticker: String, section: Area) -> AIAdvice? {
        state.aiAdvice["\(section.rawValue)|\(ticker)"]
    }

    /// Ручной запрос к Claude. Собирает все доступные данные карточки,
    /// сохраняет заключение и возвращает его. Автоматических запросов нет.
    func generateAIAdvice(row: StockRow,
                          market: Snapshot?,
                          sector: Snapshot?,
                          sectorName: String?,
                          news: [NewsItem]) async throws -> AIAdvice {
        let settings = config.settings
        guard !settings.ai.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIError.missingKey
        }

        let share: Double? = {
            guard row.section == .portfolio,
                  let value = row.livePositionValue ?? row.positionValue, value > 0 else { return nil }
            let total = rows(for: .portfolio)
                .compactMap { $0.livePositionValue ?? $0.positionValue }
                .reduce(0, +)
            guard total > 0 else { return nil }
            return value / total * 100
        }()

        let prompt = AIPrompt.make(
            row: row,
            market: market,
            vix: snapshots[config.settings.vix],
            sector: sector,
            sectorName: sectorName,
            news: news,
            thresholds: config.thresholds,
            portfolioShare: share
        )

        let text = try await ClaudeClient.complete(
            apiKey: settings.ai.apiKey,
            model: settings.ai.model,
            system: AIPrompt.system,
            prompt: prompt
        )

        let advice = AIAdvice.parse(
            text,
            ticker: row.item.ticker,
            section: row.section,
            price: row.livePrice ?? row.displayPrice,
            currency: row.currency,
            model: settings.ai.model
        )
        state.aiAdvice[advice.id] = advice
        saveState()
        return advice
    }

    /// Минимальный запрос для кнопки «Проверить подключение» в настройках.
    func testAI() async throws {
        let settings = config.settings
        _ = try await ClaudeClient.complete(
            apiKey: settings.ai.apiKey,
            model: settings.ai.model,
            system: "Отвечай предельно коротко.",
            prompt: "Ответь одним словом: работает",
            maxTokens: 2048
        )
    }
}
