import Foundation
import SwiftUI

// MARK: - Конфигурация

/// Биржа, на которой торгуется бумага. Определяет валюту цены: KASE — тенге,
/// мировая (Yahoo) — валюта котировки, обычно доллары.
enum Exchange: String, Codable, CaseIterable, Identifiable, Hashable {
    case kase, world

    var id: Self { self }

    var title: String { self == .kase ? "KASE" : "Мировая" }
    var currency: String { self == .kase ? "KZT" : "USD" }
    var symbol: String { self == .kase ? "₸" : "$" }

    var prompt: String { self == .kase ? "KZAP" : "AAPL" }
}

struct StockItem: Codable, Hashable, Identifiable {
    var ticker: String
    var exchange: Exchange = .world
    var name: String = ""
    var avgPrice: Double? = nil     // средняя цена покупки (портфель)
    var shares: Double? = nil       // количество акций (портфель)
    var targetPrice: Double? = nil  // желаемая цена входа (к покупке)
    // Устаревшие поля: нужны только для чтения старых конфигов.
    var purchaseCurrency: String? = nil  // валюта цены покупки; nil = как у котировки
    var quoteRatio: Double? = nil        // сколько ваших акций в одной бумаге котировки (GDR Air Astana = 4)
    var kaseCode: String? = nil          // старый формат: тикер Yahoo + код KASE отдельно
    var id: String { ticker }

    init(ticker: String, exchange: Exchange = .world, name: String = "",
         avgPrice: Double? = nil, shares: Double? = nil, targetPrice: Double? = nil) {
        self.ticker = ticker
        self.exchange = exchange
        self.name = name
        self.avgPrice = avgPrice
        self.shares = shares
        self.targetPrice = targetPrice
    }

    private enum CodingKeys: String, CodingKey {
        case ticker, exchange, name, avgPrice, shares, targetPrice
        case purchaseCurrency, quoteRatio, kaseCode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ticker = try c.decode(String.self, forKey: .ticker)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        avgPrice = try c.decodeIfPresent(Double.self, forKey: .avgPrice)
        shares = try c.decodeIfPresent(Double.self, forKey: .shares)
        targetPrice = try c.decodeIfPresent(Double.self, forKey: .targetPrice)
        purchaseCurrency = try c.decodeIfPresent(String.self, forKey: .purchaseCurrency)
        quoteRatio = try c.decodeIfPresent(Double.self, forKey: .quoteRatio)
        kaseCode = try c.decodeIfPresent(String.self, forKey: .kaseCode)

        if let e = try c.decodeIfPresent(Exchange.self, forKey: .exchange) {
            exchange = e
        } else if let code = kaseCode, !code.isEmpty {
            // старый формат: в тикере лежал GDR с Yahoo, а код KASE — отдельным полем
            exchange = .kase
            ticker = code
            kaseCode = nil
        } else {
            exchange = .world
        }
    }
}

struct IndexItem: Codable, Hashable, Identifiable {
    var ticker: String
    var name: String
    var id: String { ticker }
}

struct Thresholds: Codable, Equatable {
    var dayDropPct: Double = 5       // падение от закрытия предыдущего дня, %
    var dayJumpPct: Double = 8
    var weekDropPct: Double = 10
    var rsiOverbought: Double = 75
    var rsiOversold: Double = 30
    var overheatAboveSMA200Pct: Double = 30
    var drawdownLevels: [Double] = [20, 30, 40]
    var stopLossPct: Double = 20
    var profitLevels: [Double] = [50, 100]
    var volumeSpikeRatio: Double = 3
    var marketDayDropPct: Double = 2
    var marketCorrectionLevels: [Double] = [10, 20]
    var vixPanic: Double = 30
    /// Годовая волатильность, %: выше этого уровня светофор снижает балл.
    var volatilityHighPct: Double = 40
    /// Во сколько раз краткосрочная волатильность должна превысить годовую,
    /// чтобы появился сигнал о смене режима.
    var volatilitySpikeRatio: Double = 1.5

    init() {}

    private enum CodingKeys: String, CodingKey {
        case dayDropPct, dayJumpPct, weekDropPct, rsiOverbought, rsiOversold
        case overheatAboveSMA200Pct, drawdownLevels, stopLossPct, profitLevels
        case volumeSpikeRatio, marketDayDropPct, marketCorrectionLevels, vixPanic
        case volatilityHighPct, volatilitySpikeRatio
    }

    /// Старые config.json не знают про новые поля — читаем их необязательными,
    /// иначе пришлось бы сбрасывать все пороги пользователя.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Thresholds()
        dayDropPct = try c.decodeIfPresent(Double.self, forKey: .dayDropPct) ?? d.dayDropPct
        dayJumpPct = try c.decodeIfPresent(Double.self, forKey: .dayJumpPct) ?? d.dayJumpPct
        weekDropPct = try c.decodeIfPresent(Double.self, forKey: .weekDropPct) ?? d.weekDropPct
        rsiOverbought = try c.decodeIfPresent(Double.self, forKey: .rsiOverbought) ?? d.rsiOverbought
        rsiOversold = try c.decodeIfPresent(Double.self, forKey: .rsiOversold) ?? d.rsiOversold
        overheatAboveSMA200Pct = try c.decodeIfPresent(Double.self, forKey: .overheatAboveSMA200Pct) ?? d.overheatAboveSMA200Pct
        drawdownLevels = try c.decodeIfPresent([Double].self, forKey: .drawdownLevels) ?? d.drawdownLevels
        stopLossPct = try c.decodeIfPresent(Double.self, forKey: .stopLossPct) ?? d.stopLossPct
        profitLevels = try c.decodeIfPresent([Double].self, forKey: .profitLevels) ?? d.profitLevels
        volumeSpikeRatio = try c.decodeIfPresent(Double.self, forKey: .volumeSpikeRatio) ?? d.volumeSpikeRatio
        marketDayDropPct = try c.decodeIfPresent(Double.self, forKey: .marketDayDropPct) ?? d.marketDayDropPct
        marketCorrectionLevels = try c.decodeIfPresent([Double].self, forKey: .marketCorrectionLevels) ?? d.marketCorrectionLevels
        vixPanic = try c.decodeIfPresent(Double.self, forKey: .vixPanic) ?? d.vixPanic
        volatilityHighPct = try c.decodeIfPresent(Double.self, forKey: .volatilityHighPct) ?? d.volatilityHighPct
        volatilitySpikeRatio = try c.decodeIfPresent(Double.self, forKey: .volatilitySpikeRatio) ?? d.volatilitySpikeRatio
    }
}

/// Настройки AI-анализа: ключ Anthropic и выбранная модель Claude.
/// Ключ хранится локально в config.json рядом с остальными настройками.
struct AISettings: Codable, Equatable {
    var apiKey: String = ""
    var model: String = AIModels.defaultID

    init() {}

    private enum CodingKeys: String, CodingKey { case apiKey, model }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? AIModels.defaultID
    }
}

/// Что можно показывать в таблице портфеля. Настраивается в «Настройках».
enum PortfolioColumn: String, Codable, CaseIterable, Identifiable, Hashable {
    case entry
    case exit
    case price
    case purchase
    case dayChange
    case periodChange
    case value
    case shares
    case pnl
    case todayPnl
    case share
    case cost
    case drawdown
    case high52w
    case rsi
    case aboveSMA200
    case vsMarket
    case vsMarket3M
    case volumeRatio
    case target
    case liquidity
    case signals

    var id: Self { self }

    /// Подпись в настройках.
    var title: String {
        switch self {
        case .entry: "Докупка (светофор)"
        case .exit: "Выход (светофор)"
        case .price: "Цена сейчас"
        case .purchase: "Цена покупки"
        case .dayChange: "Изменение за день"
        case .periodChange: "Изменение за период"
        case .value: "Стоимость позиции"
        case .shares: "Количество акций"
        case .pnl: "Прибыль / убыток"
        case .todayPnl: "Позиция за сегодня"
        case .share: "Доля в портфеле"
        case .cost: "Вложено"
        case .drawdown: "Просадка от максимума"
        case .high52w: "52-недельный максимум"
        case .rsi: "RSI"
        case .aboveSMA200: "Отклонение от SMA200"
        case .vsMarket: "К рынку за месяц"
        case .vsMarket3M: "К рынку за 3 месяца"
        case .volumeRatio: "Объём к среднему"
        case .target: "Целевая цена"
        case .liquidity: "Ликвидность"
        case .signals: "Значки сигналов"
        }
    }

    /// Короткая подпись в шапке таблицы.
    var tableTitle: String {
        switch self {
        case .entry: "Докупка"
        case .exit: "Выход"
        case .price: "Цена"
        case .purchase: "Покупка"
        case .dayChange: "За день"
        case .periodChange: "За период"
        case .value: "Стоимость"
        case .shares: "Кол-во"
        case .pnl: "Прибыль"
        case .todayPnl: "Сегодня"
        case .share: "Доля"
        case .cost: "Вложено"
        case .drawdown: "От макс."
        case .high52w: "52-нед. макс."
        case .rsi: "RSI"
        case .aboveSMA200: "К SMA200"
        case .vsMarket: "К рынку"
        case .vsMarket3M: "К рынку 3М"
        case .volumeRatio: "Объём"
        case .target: "Цель"
        case .liquidity: "Ликвидность"
        case .signals: "Сигналы"
        }
    }

    /// По умолчанию — компактный набор, который помещается в минимальное окно.
    static let defaultColumns: [PortfolioColumn] = [
        .price, .purchase, .dayChange, .value, .pnl, .share, .signals,
    ]

    /// Колонки, которые можно выбрать в настройках. «За период» в портфеле больше нет:
    /// переключателя периода там нет, результат от покупки показывает «Прибыль».
    static var selectable: [PortfolioColumn] { allCases.filter { $0 != .periodChange } }

    /// Старые настройки: «За период» превращается в «За день», без дублей.
    static func migrate(_ list: [PortfolioColumn]) -> [PortfolioColumn] {
        var out: [PortfolioColumn] = []
        for c in list {
            let col = c == .periodChange ? .dayChange : c
            if !out.contains(col) { out.append(col) }
        }
        return out
    }
}

struct Settings: Codable, Equatable {
    var checkIntervalHours: Double = 2
    var benchmark: String = "^GSPC"
    var indices: [IndexItem] = [IndexItem(ticker: "^GSPC", name: "S&P 500"),
                                IndexItem(ticker: "^IXIC", name: "Nasdaq")]
    var vix: String = "^VIX"
    var displayCurrency: String? = nil   // валюта отображения портфеля; nil = как у бумаги

    /// AI-анализ бумаги через Claude: ключ и модель.
    var ai = AISettings()

    /// Какие параметры показывать в таблице портфеля. На «К покупке» не влияет.
    var portfolioColumns: [PortfolioColumn] = PortfolioColumn.defaultColumns

    init() {}

    private enum CodingKeys: String, CodingKey {
        case checkIntervalHours, benchmark, indices, vix, displayCurrency, portfolioColumns, ai
    }

    // Старые config.json не знают про новые поля — читаем их необязательными.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checkIntervalHours = try c.decodeIfPresent(Double.self, forKey: .checkIntervalHours) ?? 2
        benchmark = try c.decodeIfPresent(String.self, forKey: .benchmark) ?? "^GSPC"
        indices = try c.decodeIfPresent([IndexItem].self, forKey: .indices)
            ?? [IndexItem(ticker: "^GSPC", name: "S&P 500"),
                IndexItem(ticker: "^IXIC", name: "Nasdaq")]
        vix = try c.decodeIfPresent(String.self, forKey: .vix) ?? "^VIX"
        displayCurrency = try c.decodeIfPresent(String.self, forKey: .displayCurrency)
        portfolioColumns = PortfolioColumn.migrate(
            try c.decodeIfPresent([PortfolioColumn].self, forKey: .portfolioColumns)
                ?? PortfolioColumn.defaultColumns)
        ai = try c.decodeIfPresent(AISettings.self, forKey: .ai) ?? AISettings()
    }
}

struct Config: Codable, Equatable {
    var settings = Settings()
    var thresholds = Thresholds()
    var portfolio: [StockItem] = []
    var watchlist: [StockItem] = []

    init() {}

    // Если формат порогов/настроек поменяется в новой версии, списки бумаг не теряем.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = (try? c.decode(Settings.self, forKey: .settings)) ?? Settings()
        thresholds = (try? c.decode(Thresholds.self, forKey: .thresholds)) ?? Thresholds()
        portfolio = (try? c.decode([StockItem].self, forKey: .portfolio)) ?? []
        watchlist = (try? c.decode([StockItem].self, forKey: .watchlist)) ?? []
    }

    static var starter: Config {
        // Списки бумаг при первом запуске пустые: личный портфель каждый
        // добавляет сам кнопкой «+», в репозитории чужих позиций нет.
        Config()
    }
}

// MARK: - Сигналы

enum Area: String, Codable, Hashable {
    case portfolio, watchlist, market

    var title: String {
        switch self {
        case .portfolio: "Портфель"
        case .watchlist: "К покупке"
        case .market: "Рынок"
        }
    }
}

enum Kind: String, Codable, Hashable, CaseIterable {
    case warn, risk, buy, info

    var emoji: String {
        switch self {
        case .warn: "🔴"
        case .risk: "🟠"
        case .buy: "🟢"
        case .info: "🔵"
        }
    }
    var color: Color {
        switch self {
        case .warn: .red
        case .risk: .orange
        case .buy: .green
        case .info: .blue
        }
    }
    var order: Int { Kind.allCases.firstIndex(of: self)! }
    var title: String {
        switch self {
        case .warn: "Тревога"
        case .risk: "Риск отката"
        case .buy: "Возможность"
        case .info: "К сведению"
        }
    }
}

struct Signal: Codable, Hashable, Identifiable {
    var key: String
    var section: Area
    var ticker: String
    var name: String
    var kind: Kind
    var title: String
    var text: String
    var id: String { key }
}

struct HistoryEntry: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var signal: Signal
}

struct PersistedState: Codable {
    var active: [String: Date] = [:]
    var history: [HistoryEntry] = []
    /// Последнее заключение AI по бумаге, ключ — "раздел|тикер".
    /// Живёт до следующего явного запроса пользователя.
    var aiAdvice: [String: AIAdvice] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey { case active, history, aiAdvice }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try c.decodeIfPresent([String: Date].self, forKey: .active) ?? [:]
        history = try c.decodeIfPresent([HistoryEntry].self, forKey: .history) ?? []
        aiAdvice = try c.decodeIfPresent([String: AIAdvice].self, forKey: .aiAdvice) ?? [:]
    }
}

/// Ликвидность бумаги: насколько легко войти в позицию и выйти из неё, не сдвигая цену.
struct Liquidity: Hashable {
    enum Level: Int, Comparable, CaseIterable {
        case veryLow = 0, low, medium, high

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        var title: String {
            switch self {
            case .veryLow: "очень низкая"
            case .low: "низкая"
            case .medium: "средняя"
            case .high: "высокая"
            }
        }

        var short: String {
            switch self {
            case .veryLow: "очень низкая"
            case .low: "низкая"
            case .medium: "средняя"
            case .high: "высокая"
            }
        }
    }

    let level: Level
    /// Оборот за торговый день в валюте котировки (у KASE — за последнюю сессию,
    /// у мировых бумаг — среднее за 20 дней).
    let turnover: Double?
    let currency: String?
    /// Число сделок: KASE отдаёт за сессию, Yahoo — нет.
    let deals: Int?
    /// Официальный класс ликвидности KASE: 1 — высокий, 3 — низкий.
    let kaseClass: Int?
    /// Сколько дней из последних `totalDays` бумага вообще торговалась.
    let tradedDays: Int?
    let totalDays: Int?

    /// Порог дневного оборота в долларовом эквиваленте: high / medium / low.
    /// Ниже low — очень низкая ликвидность.
    private static let usdThresholds: (high: Double, medium: Double, low: Double) = (20_000_000, 2_000_000, 200_000)

    /// Грубый пересчёт в доллары — только для порогов, не для показа сумм.
    private static let usdPerUnit: [String: Double] = [
        "USD": 1, "EUR": 1.1, "GBP": 1.27, "KZT": 0.0019, "RUB": 0.011,
    ]

    /// Пороги для тенге, если биржа не сообщила свой класс ликвидности.
    static let kztThresholds: (high: Double, medium: Double, low: Double) = (1_000_000_000, 200_000_000, 20_000_000)

    static func kaseLevel(_ cls: Int) -> Level {
        switch cls {
        case 1: return .high
        case 2: return .medium
        default: return .low
        }
    }

    static func level(turnover: Double?, currency: String?) -> Level {
        guard let turnover, turnover > 0 else { return .veryLow }
        let norm: (code: String, factor: Double) = currency.map(FX.normalize) ?? (code: "USD", factor: 1)
        // Пенсы переводим в фунты, иначе порог завышается в 100 раз.
        let value = turnover / norm.factor
        // У тенге своя шкала: местный рынок на порядки меньше американского.
        let rate = usdPerUnit[norm.code] ?? 1   // долларов за единицу валюты
        let limits = norm.code == "KZT" ? kztThresholds
            : (high: usdThresholds.high / rate,
               medium: usdThresholds.medium / rate,
               low: usdThresholds.low / rate)
        if value >= limits.high { return .high }
        if value >= limits.medium { return .medium }
        if value >= limits.low { return .low }
        return .veryLow
    }
}

// MARK: - Рыночные данные

struct Bar {
    let date: Date
    let close: Double
    let volume: Double
    /// Цены внутри дня; nil, если источник их не отдал.
    var open: Double? = nil
    var high: Double? = nil
    var low: Double? = nil
}

/// Дневная свеча: четыре цены одного торгового дня.
struct Candle: Hashable, Identifiable {
    let date: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double

    var id: Date { date }
    /// Свеча белая (растёт) или чёрная (падает).
    var isUp: Bool { close >= open }
    /// Тело свечи: от открытия до закрытия.
    var bodyLow: Double { min(open, close) }
    var bodyHigh: Double { max(open, close) }
}

/// Торговые окна сессии из Yahoo: премаркет, регулярные торги, послеторги.
struct TradingWindow {
    let pre: ClosedRange<Date>?
    let regular: ClosedRange<Date>?
    let post: ClosedRange<Date>?
}

struct QuoteMeta {
    let currency: String?
    let name: String?
    // Поля для живой карточки; старые вызовы их не передают.
    var previousClose: Double? = nil
    var chartPreviousClose: Double? = nil
    var marketPrice: Double? = nil
    var marketTime: Date? = nil
    /// Цена с учётом премаркета/послеторгов, если биржа их отдаёт.
    var extendedPrice: Double? = nil
    var tradingWindow: TradingWindow? = nil
}

/// Шкала годовой волатильности — чтобы число читалось без справочника.
/// Границы взяты по акциям: индекс ~15–20%, крупная стабильная компания ~20–35%,
/// малая или «мемная» бумага — 60% и выше.
enum VolatilityBand: Int, Comparable, CaseIterable {
    case calm = 0, normal, high, extreme

    init(_ value: Double) {
        switch value {
        case ..<25: self = .calm
        case ..<40: self = .normal
        case ..<60: self = .high
        default: self = .extreme
        }
    }

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .calm: "спокойная"
        case .normal: "умеренная"
        case .high: "высокая"
        case .extreme: "очень высокая"
        }
    }
}

struct Snapshot {
    let ticker: String
    let lastDate: Date
    let price: Double
    let dayChg: Double
    let dayAbs: Double           // изменение за день в валюте, на 1 акцию
    let weekChg: Double?
    let monthChg: Double?
    /// Изменение за год и за всю доступную историю (до 2 лет).
    let chgYear: Double?
    let chgAll: Double?
    let high52w: Double
    let drawdown: Double          // % от 52-нед. максимума (≤ 0)
    let sma50: Double?
    let sma200: Double?
    let rsi: Double?
    let volRatio: Double?
    /// Годовая волатильность, %: разброс дневных доходностей за последний год.
    let volatility: Double?
    let goldenCrossRecent: Bool
    let deathCrossRecent: Bool
    let crossedBelowSMA200Recent: Bool
    // история за последний год — для графиков
    let dates: [Date]
    let closes: [Double]
    let sma50Series: [Double?]
    let sma200Series: [Double?]
    /// Свечи тех же дней, что и `closes` (для свечного графика).
    let candles: [Candle]
    /// Вся загруженная история (до 2 лет) — для режима «всё время».
    let historyCandles: [Candle]
    /// Ликвидность: средний оборот, число сделок, класс KASE.
    let liquidity: Liquidity?

    /// Последние `n` цен закрытия (для спарклайна).
    func tail(_ n: Int) -> [Double] { Array(closes.suffix(n)) }

    /// Источник отдал настоящие OHLC-цены, значит свечи осмысленны.
    var hasOHLC: Bool { candles.contains { $0.high > $0.low } }

    /// Изменение цены за `bars` торговых дней, %.
    func change(_ bars: Int) -> Double? {
        guard closes.count > bars else { return nil }
        let first = closes[closes.count - 1 - bars], last = closes[closes.count - 1]
        guard first > 0 else { return nil }
        return (last / first - 1) * 100
    }

    var aboveSMA200: Double? { sma200.map { (price / $0 - 1) * 100 } }
    var isStale: Bool { Date().timeIntervalSince(lastDate) > 6 * 86_400 }

    /// Словесная оценка волатильности: спокойная / умеренная / высокая / очень высокая.
    var volatilityBand: VolatilityBand? { volatility.map(VolatilityBand.init) }

    /// Наклон SMA200 за последние 20 торговых дней, %: средняя растёт или падает.
    var sma200Slope: Double? {
        let series = sma200Series.compactMap { $0 }
        guard series.count > 20, series[series.count - 21] > 0 else { return nil }
        return (series[series.count - 1] / series[series.count - 21] - 1) * 100
    }

    /// Короткое описание тренда для интерфейса.
    var trendSummary: String? {
        guard let s50 = sma50, let s200 = sma200 else { return nil }
        let above200 = price > s200
        let above50 = price > s50
        let slope = sma200Slope
        let rising = (slope ?? 0) > 0.2
        let falling = (slope ?? 0) < -0.2
        let slopeText = slope.map { String(format: "SMA200 %@%.1f%% за месяц", $0 >= 0 ? "+" : "", $0) } ?? "SMA200 без наклона"
        if above200 && above50 && rising {
            return "Тренд вверх: цена выше SMA50 и SMA200, \(slopeText)"
        }
        if !above200 && !above50 && falling {
            return "Тренд вниз: цена ниже SMA50 и SMA200, \(slopeText)"
        }
        return "Тренд смешанный: цена \(above200 ? "выше" : "ниже") SMA200, \(above50 ? "выше" : "ниже") SMA50, \(slopeText)"
    }

    /// Состояние тренда: 1 — вверх, −1 — вниз, 0 — смешанный.
    var trendState: Int {
        guard let s50 = sma50, let s200 = sma200 else { return 0 }
        let above200 = price > s200
        let above50 = price > s50
        let slope = sma200Slope ?? 0
        if above200 && above50 && slope > 0.2 { return 1 }
        if !above200 && !above50 && slope < -0.2 { return -1 }
        return 0
    }
}

// MARK: - Таблица «К покупке»

/// Период, за который в таблице показывается изменение цены.
enum TrendPeriod: String, CaseIterable, Identifiable {
    case day, week, month, year, all

    var id: Self { self }

    var title: String {
        switch self {
        case .day: return "День"
        case .week: return "Неделя"
        case .month: return "Месяц"
        case .year: return "Год"
        case .all: return "Всё время"
        }
    }

    /// Короткая подпись для переключателя: D / W / M / Y / ∞.
    var short: String {
        switch self {
        case .day: return "D"
        case .week: return "W"
        case .month: return "M"
        case .year: return "Y"
        case .all: return "∞"
        }
    }

    /// Подпись колонки: «за месяц» и т.п.
    var columnTitle: String { "за " + title.lowercased() }

    /// Сколько дневных баров показывать на графике; nil — внутридневной вид.
    var chartBars: Int? {
        switch self {
        case .day, .week: nil
        case .month: 22
        case .year: 252
        case .all: Int.max
        }
    }

    /// Параметры Yahoo для внутридневного графика (D и W).
    var intradaySpec: (range: String, interval: String)? {
        switch self {
        case .day: ("1d", "5m")
        case .week: ("5d", "30m")
        default: nil
        }
    }

    func value(_ s: Snapshot?) -> Double? {
        guard let s else { return nil }
        switch self {
        case .day: return s.dayChg
        case .week: return s.weekChg
        case .month: return s.change(22)
        case .year: return s.chgYear
        case .all: return s.chgAll
        }
    }
}

// MARK: - Форматирование
enum Fmt {
    static func pct(_ v: Double?, _ digits: Int = 1) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%+.\(digits)f%%", v)
    }
    static func num(_ v: Double?, _ digits: Int = 2) -> String {
        guard let v, v.isFinite else { return "—" }
        return v.formatted(.number.precision(.fractionLength(digits)))
    }
    static func color(_ v: Double?) -> Color {
        guard let v else { return .secondary }
        return v > 0 ? .green : (v < 0 ? .red : .primary)
    }
    /// Сумма в валюте: «1 234,56 $». signed — со знаком «+»/«−».
    static func money(_ v: Double?, _ currency: String?, signed: Bool = false, digits: Int = 2) -> String {
        guard let v, v.isFinite else { return "—" }
        let body: String
        if let currency, !currency.isEmpty {
            body = abs(v).formatted(.currency(code: currency).precision(.fractionLength(digits)))
        } else {
            body = abs(v).formatted(.number.precision(.fractionLength(digits)))
        }
        if signed { return (v > 0 ? "+" : (v < 0 ? "−" : "")) + body }
        return v < 0 ? "−" + body : body
    }

    /// Количество акций: целое без дробной части, дробное — до 4 знаков.
    static func shares(_ v: Double?) -> String {
        guard let v else { return "—" }
        return v.rounded() == v ? String(Int(v)) : v.formatted(.number.precision(.fractionLength(0...4)))
    }

    /// Короткая сумма для тесных мест: «1,2 млрд $», «58,6 млн ₸», «240 тыс. $».
    static func compactMoney(_ v: Double?, _ currency: String?) -> String {
        guard let v, v.isFinite else { return "—" }
        let a = abs(v)
        let scaled: Double
        let suffix: String
        switch a {
        case 1_000_000_000...: (scaled, suffix) = (v / 1_000_000_000, "млрд")
        case 1_000_000...: (scaled, suffix) = (v / 1_000_000, "млн")
        case 10_000...: (scaled, suffix) = (v / 1_000, "тыс.")
        default: (scaled, suffix) = (v, "")
        }
        let digits = suffix.isEmpty ? 0 : (abs(scaled) < 10 ? 1 : 0)
        let number = scaled.formatted(.number.precision(.fractionLength(digits)))
        let sym = currency.map { FX.symbol(FX.normalize($0).code) } ?? ""
        return suffix.isEmpty ? "\(number) \(sym)" : "\(number) \(suffix) \(sym)"
    }

    static func parse(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}
