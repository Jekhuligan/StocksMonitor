import Foundation

/// Загрузка дневных котировок из Yahoo Finance (chart API, без ключей).
enum YahooClient {
    struct ChartData {
        let bars: [Bar]
        let meta: QuoteMeta
    }

    enum FetchError: LocalizedError {
        case notFound(String), noData
        var errorDescription: String? {
            switch self {
            case .notFound(let s): "не найден (\(s))"
            case .noData: "нет данных"
            }
        }
    }

    private struct Response: Decodable {
        let chart: Chart
        struct Chart: Decodable { let result: [Result]?; let error: Err? }
        struct Err: Decodable { let code: String?; let description: String? }
        struct Result: Decodable { let meta: Meta; let timestamp: [Double]?; let indicators: Indicators }
        struct Meta: Decodable {
            let currency: String?
            let longName: String?
            let shortName: String?
            // Для живой цены: последняя сделка, предыдущее закрытие и окна сессии.
            let regularMarketPrice: Double?
            let regularMarketTime: Double?
            let previousClose: Double?
            let chartPreviousClose: Double?
            let fulldayPrice: Double?
            let hasPrePostMarketData: Bool?
            let currentTradingPeriod: Trading?

            struct Trading: Decodable {
                let pre: Window?
                let regular: Window?
                let post: Window?
                struct Window: Decodable { let start: Double; let end: Double }
            }
        }
        struct Indicators: Decodable { let quote: [Quote]; let adjclose: [Adj]? }
        struct Quote: Decodable {
            let open: [Double?]?
            let high: [Double?]?
            let low: [Double?]?
            let close: [Double?]?
            let volume: [Double?]?
        }
        struct Adj: Decodable { let adjclose: [Double?]? }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"]
        return URLSession(configuration: c)
    }()

    static func fetch(_ ticker: String, range: String = "2y", interval: String = "1d") async throws -> ChartData {
        let path = ticker.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ticker
        let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(path)?range=\(range)&interval=\(interval)&includeAdjustedClose=true")!
        let (data, _) = try await session.data(from: url)
        let r = try JSONDecoder().decode(Response.self, from: data)
        if let e = r.chart.error { throw FetchError.notFound(e.description ?? e.code ?? "?") }
        guard let res = r.chart.result?.first, let ts = res.timestamp, let q = res.indicators.quote.first else {
            throw FetchError.noData
        }
        let closes = res.indicators.adjclose?.first?.adjclose ?? q.close ?? []
        let vols = q.volume ?? []
        let opens = q.open ?? [], highs = q.high ?? [], lows = q.low ?? []
        func at(_ arr: [Double?], _ i: Int) -> Double? {
            guard i < arr.count, let v = arr[i], v.isFinite else { return nil }
            return v
        }
        var bars: [Bar] = []
        bars.reserveCapacity(ts.count)
        for i in ts.indices {
            guard i < closes.count, let c = closes[i], c.isFinite else { continue }
            let v = (i < vols.count ? vols[i] : nil) ?? 0
            // Свечи строим в масштабе скорректированного закрытия, иначе дивиденды и
            // сплиты разъезжаются с линией цены и с индикаторами.
            let rawClose = at(q.close ?? [], i)
            let f = (rawClose.flatMap { $0 > 0 ? c / $0 : nil }) ?? 1
            let o = at(opens, i).map { $0 * f } ?? c
            let h = at(highs, i).map { $0 * f } ?? max(c, o)
            let l = at(lows, i).map { $0 * f } ?? min(c, o)
            bars.append(Bar(date: Date(timeIntervalSince1970: ts[i]), close: c, volume: v,
                            open: o, high: max(h, max(o, c)), low: min(l, min(o, c))))
        }
        func dateRange(_ w: Response.Meta.Trading.Window?) -> ClosedRange<Date>? {
            guard let w else { return nil }
            let a = Date(timeIntervalSince1970: w.start)
            let b = Date(timeIntervalSince1970: w.end)
            return a <= b ? a...b : nil
        }
        let trading = res.meta.currentTradingPeriod.map {
            TradingWindow(pre: dateRange($0.pre),
                          regular: dateRange($0.regular),
                          post: dateRange($0.post))
        }

        return ChartData(bars: bars,
                         meta: QuoteMeta(currency: res.meta.currency,
                                         name: res.meta.longName ?? res.meta.shortName,
                                         previousClose: res.meta.previousClose,
                                         chartPreviousClose: res.meta.chartPreviousClose,
                                         marketPrice: res.meta.regularMarketPrice,
                                         marketTime: res.meta.regularMarketTime.map { Date(timeIntervalSince1970: $0) },
                                         extendedPrice: res.meta.fulldayPrice,
                                         tradingWindow: trading))
    }

    /// Живая цена по одному тикеру: последняя сделка и предыдущее закрытие.
    /// Yahoo отдаёт её с задержкой до ~15 минут — это не биржевой стакан.
    static func fetchLive(_ ticker: String) async throws -> LiveQuote {
        // Дневной интервал отдаёт тот же meta (цену, закрытие, окна сессии),
        // но весит ~1 КБ вместо сотен килобайт внутридневных баров.
        let d = try await fetch(ticker, range: "1d", interval: "1d")
        guard let last = d.bars.last else { throw FetchError.noData }
        let phase = MarketPhase.detect(window: d.meta.tradingWindow)
        // Премаркет/послеторги Yahoo отдаёт отдельным полем: показываем его
        // только когда регулярная сессия закрыта.
        let extended = (phase == .pre || phase == .post) ? d.meta.extendedPrice : nil
        return LiveQuote(price: d.meta.marketPrice ?? last.close,
                         previousClose: d.meta.previousClose ?? d.meta.chartPreviousClose,
                         time: d.meta.marketTime ?? last.date,
                         currency: d.meta.currency,
                         extendedPrice: extended,
                         phase: phase)
    }
}

/// Фаза торгов по данным Yahoo: регулярная сессия, премаркет, послеторги или закрыто.
enum MarketPhase {
    case pre, regular, post, closed

    var title: String {
        switch self {
        case .pre: "премаркет"
        case .regular: "торги"
        case .post: "послеторги"
        case .closed: "рынок закрыт"
        }
    }

    static func detect(now: Date = Date(), window: TradingWindow?) -> MarketPhase? {
        guard let window, let regular = window.regular else { return nil }
        if regular.contains(now) { return .regular }
        if let pre = window.pre, pre.contains(now) { return .pre }
        if let post = window.post, post.contains(now) { return .post }
        return .closed
    }
}

/// Последняя цена по одному тикеру — для обновления открытой карточки.
struct LiveQuote {
    /// В валюте котировки.
    let price: Double
    let previousClose: Double?
    let time: Date
    let currency: String?
    /// Цена премаркета/послеторгов, если сессия расширенная.
    var extendedPrice: Double? = nil
    var phase: MarketPhase? = nil

    var dayChg: Double? {
        guard let previousClose, previousClose > 0 else { return nil }
        return (price / previousClose - 1) * 100
    }

    /// Цена, которую показываем крупно: в премаркет/послеторги — цену расширенной сессии.
    var shownPrice: Double { extendedPrice ?? price }

    /// Дневное изменение от прошлого закрытия — для показанной цены.
    var shownChg: Double? {
        guard let previousClose, previousClose > 0 else { return nil }
        return (shownPrice / previousClose - 1) * 100
    }
}

/// Валюты и курсы.
enum FX {
    /// Валюты, которые можно выбрать в интерфейсе.
    static let choices = ["USD", "KZT", "EUR", "GBP", "RUB"]

    static func symbol(_ c: String) -> String {
        switch c {
        case "USD": "$"
        case "KZT": "₸"
        case "EUR": "€"
        case "GBP": "£"
        case "RUB": "₽"
        default: c
        }
    }

    /// Пенсы (GBp/GBX) — это фунты / 100.
    static func normalize(_ c: String) -> (code: String, factor: Double) {
        (c == "GBp" || c == "GBX") ? ("GBP", 100) : (c.uppercased(), 1)
    }
}

/// Технические индикаторы.
enum TA {
    static func sma(_ x: [Double], _ n: Int) -> [Double?] {
        var out = [Double?](repeating: nil, count: x.count)
        guard x.count >= n else { return out }
        var sum = x[0..<n].reduce(0, +)
        out[n - 1] = sum / Double(n)
        for i in n..<x.count {
            sum += x[i] - x[i - n]
            out[i] = sum / Double(n)
        }
        return out
    }

    /// RSI по Уайлдеру.
    static func rsi(_ x: [Double], period: Int = 14) -> [Double?] {
        var out = [Double?](repeating: nil, count: x.count)
        guard x.count > period else { return out }
        var gain = 0.0, loss = 0.0
        for i in 1...period {
            let d = x[i] - x[i - 1]
            if d > 0 { gain += d } else { loss -= d }
        }
        let p = Double(period)
        gain /= p; loss /= p
        func value(_ g: Double, _ l: Double) -> Double { l == 0 ? 100 : 100 - 100 / (1 + g / l) }
        out[period] = value(gain, loss)
        for i in (period + 1)..<x.count {
            let d = x[i] - x[i - 1]
            gain = (gain * (p - 1) + max(d, 0)) / p
            loss = (loss * (p - 1) + max(-d, 0)) / p
            out[i] = value(gain, loss)
        }
        return out
    }

    /// Годовая волатильность, %: стандартное отклонение дневных лог-доходностей,
    /// приведённое к году (×√252). `window` — сколько последних дней учитывать.
    ///
    /// Это разброс цены, а не направление: σ = 30% значит, что годовой ход
    /// примерно ±30%, но не говорит, вверх он или вниз.
    static func volatility(_ x: [Double], window: Int = 252, minReturns: Int = 30) -> Double? {
        let closes = Array(x.suffix(window + 1))
        guard closes.count > minReturns else { return nil }
        let returns: [Double] = (1..<closes.count).compactMap { i in
            guard closes[i - 1] > 0, closes[i] > 0 else { return nil }
            return log(closes[i] / closes[i - 1])
        }
        guard returns.count >= minReturns else { return nil }
        let mean = returns.reduce(0, +) / Double(returns.count)
        let variance = returns.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(returns.count - 1)
        guard variance.isFinite, variance >= 0 else { return nil }
        return variance.squareRoot() * 252.0.squareRoot() * 100
    }

    /// Было ли пересечение fast через slow за последние `bars` дней (и в какую сторону сейчас).
    static func recentCross(_ fast: [Double?], _ slow: [Double?], up: Bool, bars: Int = 5) -> Bool {
        let diffs: [Double] = zip(fast, slow).compactMap { f, s in
            guard let f, let s else { return nil }
            return f - s
        }
        guard diffs.count >= bars + 1 else { return false }
        let signs = diffs.suffix(bars + 1).map { $0 > 0 }
        guard zip(signs, signs.dropFirst()).contains(where: { $0 != $1 }) else { return false }
        return up ? signs.last! : !signs.last!
    }

    static func snapshot(ticker: String, bars: [Bar], currency: String? = nil) -> Snapshot? {
        guard bars.count >= 2 else { return nil }   // свежие IPO: считаем всё, на что хватает истории
        let close = bars.map(\.close)
        let n = close.count
        let price = close[n - 1]
        func pct(_ a: Double, _ b: Double) -> Double { (a / b - 1) * 100 }

        let s50 = sma(close, 50), s200 = sma(close, 200), r = rsi(close)
        let high = close.suffix(252).max() ?? price

        var volRatio: Double?
        if n > 21 {
            let avg = bars[(n - 21)..<(n - 1)].map(\.volume).reduce(0, +) / 20
            if avg > 0 { volRatio = bars[n - 1].volume / avg }
        }

        // Волатильность считаем по всей загруженной истории (до 2 лет), но берём
        // последний год: на длинном окне она устойчивее дневной.
        let volatility = TA.volatility(close)

        // Ликвидность: средний дневной оборот за 20 торговых дней (цена × объём)
        // и доля дней, когда бумага вообще торговалась.
        let liqBars = Array(bars.suffix(20))
        let tradedDays = liqBars.filter { $0.volume > 0 }.count
        let avgTurnover = liqBars.isEmpty ? nil
            : liqBars.map { $0.close * $0.volume }.reduce(0, +) / Double(liqBars.count)
        // Ни одного дня с объёмом — это не «никто не торгует», а источник не отдаёт объём
        // (часть фондов, индексы, иностранные бумаги). Неизвестную ликвидность не выдаём
        // за очень низкую: иначе бумага получает «Выходить» из-за пробела в данных.
        let liquidity: Liquidity? = tradedDays == 0 ? nil : Liquidity(
            level: Liquidity.level(turnover: avgTurnover, currency: currency),
            turnover: avgTurnover,
            currency: currency,
            deals: nil,
            kaseClass: nil,
            tradedDays: tradedDays,
            totalDays: liqBars.count
        )
        let closeOpt = close.map { Optional($0) }
        // «За год» — 252 бара; если истории меньше, но её прилично, берём всё что есть.
        let yearChg: Double? = n > 252 ? pct(price, close[n - 253])
                            : (n >= 200 ? pct(price, close[0]) : nil)
        let allChg: Double? = n > 1 ? pct(price, close[0]) : nil

        return Snapshot(
            ticker: ticker,
            lastDate: bars[n - 1].date,
            price: price,
            dayChg: pct(price, close[n - 2]),
            dayAbs: price - close[n - 2],
            weekChg: n > 6 ? pct(price, close[n - 6]) : nil,
            monthChg: n > 22 ? pct(price, close[n - 22]) : nil,
            chgYear: yearChg,
            chgAll: allChg,
            high52w: high,
            drawdown: min(0, pct(price, high)),
            sma50: s50.last ?? nil,
            sma200: s200.last ?? nil,
            rsi: r.last ?? nil,
            volRatio: volRatio,
            volatility: volatility,
            goldenCrossRecent: recentCross(s50, s200, up: true),
            deathCrossRecent: recentCross(s50, s200, up: false),
            crossedBelowSMA200Recent: recentCross(closeOpt, s200, up: false),
            dates: Array(bars.suffix(252).map(\.date)),
            closes: Array(close.suffix(252)),
            sma50Series: Array(s50.suffix(252)),
            sma200Series: Array(s200.suffix(252)),
            candles: bars.suffix(252).map { b in
                Candle(date: b.date,
                       open: b.open ?? b.close,
                       high: b.high ?? b.close,
                       low: b.low ?? b.close,
                       close: b.close)
            },
            historyCandles: bars.map { b in
                Candle(date: b.date,
                       open: b.open ?? b.close,
                       high: b.high ?? b.close,
                       low: b.low ?? b.close,
                       close: b.close)
            },
            liquidity: liquidity
        )
    }
}
