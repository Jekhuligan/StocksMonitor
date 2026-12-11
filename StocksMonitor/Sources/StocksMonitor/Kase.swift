import Foundation

/// Котировка с Казахстанской фондовой биржи (KASE).
struct KaseQuote {
    let code: String
    let name: String?
    let currency: String      // KZT для акций, USD для депозитарных расписок
    let price: Double         // цена последней сделки
    let dayChg: Double?       // изменение за день, %
    let date: Date?           // дата последней сделки
    /// Оборот за последнюю сессию в валюте котировки.
    let turnover: Double?
    /// Число сделок за сессию.
    let deals: Int?
    /// Официальный класс ликвидности KASE: 1 — высокий, 2 — средний, 3 — низкий.
    let liquidityClass: Int?
}

/// Текущие котировки с сайта KASE.
///
/// У биржи нет бесплатного публичного API с историей: IRIS API и «Рыночные цены»
/// предоставляются по подписке, а на сайте открыты только страницы с итогами дня.
/// Поэтому отсюда берём цену, дневное изменение и валюту, а историю для
/// индикаторов (SMA, RSI, 52-нед. максимум) — с Yahoo по GDR/ADR той же компании.
enum KaseClient {
    enum FetchError: LocalizedError {
        case badResponse(Int)
        case noData

        var errorDescription: String? {
            switch self {
            case .badResponse(let code): "сайт KASE ответил \(code)"
            case .noData: "не удалось разобрать таблицу KASE"
            }
        }
    }

    /// «Акции и ADR/GDR» — таблица итогов торгов обновляется в течение дня.
    static let pageURL = URL(string: "https://kase.kz/ru/markets/shares-and-adr-gdr")!

    /// Время последней сделки в JSON на странице: «2026-12-04T16:14:20» (Алматы).
    private static let tradeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Almaty")
        return f
    }()

    /// Код KASE → тикер Yahoo с историей той же компании (обычно GDR на LSE).
    /// Нужен только для индикаторов: у KASE нет бесплатного API с историей.
    static let yahooProxy: [String: String] = [
        "KZAP": "KAP.IL",       // Казатомпром
        "HSBK": "HSBK.IL",      // Halyk Bank
        "AIRA": "AIRA.IL",      // Air Astana
        "KSPI": "KSPI",         // Kaspi.kz (Nasdaq)
        "FRHC": "FRHC",         // Freedom Holding (Nasdaq)
        "FRHC_KZ": "FRHC",
    ]

    private static let currencies: Set<String> = ["KZT", "USD", "EUR", "GBP", "RUB", "GBp", "GBX"]

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 25
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"]
        return URLSession(configuration: c)
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Almaty")
        return f
    }()

    // MARK: - Сессия

    /// Основная сессия KASE: 11:30–17:30 по Алматы, по будням.
    /// Нужна только для подписи «торги / закрыт» в карточке.
    static func isTrading(now: Date = Date()) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Almaty") ?? .current
        let c = cal.dateComponents([.weekday, .hour, .minute], from: now)
        guard let weekday = c.weekday, (2...6).contains(weekday) else { return false }   // Пн–Пт
        let minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return minutes >= 11 * 60 + 30 && minutes <= 17 * 60 + 30
    }

    // MARK: - Загрузка

    /// Все котировки со страницы, по коду инструмента. Сайт биржи иногда не отвечает
    /// с первого раза — делаем одну повторную попытку.
    static func fetchQuotes() async throws -> [String: KaseQuote] {
        do {
            return try await load()
        } catch {
            try? await Task.sleep(for: .seconds(1))
            return try await load()
        }
    }

    private static func load() async throws -> [String: KaseQuote] {
        var req = URLRequest(url: pageURL)
        req.setValue("ru", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw FetchError.badResponse(http.statusCode)
        }
        guard let html = String(data: data, encoding: .utf8) else { throw FetchError.noData }
        let quotes = parse(html, almaty: dayFormatter)
        guard !quotes.isEmpty else { throw FetchError.noData }
        return quotes
    }

    /// Достаёт нужные бумаги. Ошибки загрузки не критичны: вызывающий оставляет
    /// цены с Yahoo, если биржа недоступна.
    static func fetchQuotes(for codes: Set<String>) async throws -> [String: KaseQuote] {
        let all = try await fetchQuotes()
        return all.filter { codes.contains($0.key) }
    }

    /// Список акций KASE (в тенге) для подсказок в редакторе.
    static func instruments() async -> [TickerSuggestion] {
        guard let quotes = try? await fetchQuotes() else { return [] }
        return quotes.values
            .filter { $0.currency == "KZT" }
            .map { TickerSuggestion(ticker: $0.code, name: $0.name ?? $0.code, detail: "KASE · ₸") }
            .sorted { $0.ticker < $1.ticker }
    }

    // MARK: - Разбор HTML

    /// Живые данные из JSON, встроенного в страницу: последняя сделка и её время.
    /// Таблица «Результаты торгов» отстаёт на одну сделку, поэтому цену берём отсюда.
    private struct LiveInfo {
        let price: Double?
        let time: Date?
    }

    private static func liveQuotes(_ html: String) -> [String: LiveInfo] {
        // Порядок полей в JSON страницы фиксирован: code, sec_type, price … date0.
        let pattern = #""code":"([A-Z0-9_]+)","sec_type":"share","price":([0-9.]+|null),"close_price":[^,]*,"best_bid":[^,]*,"best_offer":[^,]*,"volkzt":[^,]*,"volusd":[^,]*,"date0":"([^"]+)""#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let ns = html as NSString
        var out: [String: LiveInfo] = [:]
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let code = ns.substring(with: m.range(at: 1))
            let rawPrice = ns.substring(with: m.range(at: 2))
            let price = rawPrice == "null" ? nil : Double(rawPrice)
            let time = tradeFormatter.date(from: ns.substring(with: m.range(at: 3)))
            // Если по коду несколько объектов — оставляем самый свежий.
            if let old = out[code], let t1 = old.time, let t2 = time, t2 < t1 { continue }
            out[code] = LiveInfo(price: price, time: time)
        }
        return out
    }

    /// Таблицы на странице: «Доступные к торгам инструменты» (10 колонок) и
    /// «Результаты торгов» (12 колонок).
    static func parse(_ html: String, almaty: DateFormatter) -> [String: KaseQuote] {
        struct Info { var name: String?; var currency: String?; var price: Double?; var date: Date?; var cls: Int? }
        struct Deal { var price: Double; var chg: Double?; var turnover: Double?; var deals: Int? }

        var info: [String: Info] = [:]
        var deals: [String: Deal] = [:]
        var order: [String] = []

        for cells in rows(html) {
            guard let code = cells.first, !code.isEmpty else { continue }
            if cells.count >= 12,
               let last = number(cells[7]) {
                // Код | Режим | Bid | Ask | Open | Max | Min | Last | Chg% | Avg | Сделки | Объём, млн KZT
                let turnoverMln = number(cells[11])
                deals[code] = Deal(price: last,
                                   chg: number(cells[8]),
                                   turnover: turnoverMln.map { $0 * 1_000_000 },
                                   deals: number(cells[10]).map { Int($0) })
                if info[code] == nil { order.append(code) }
            } else if cells.count >= 10, currencies.contains(cells[4]) {
                // Код | Компания | ISIN | Вид | Валюта | Цена | Объём | Дата сделки | Класс ликвидности | ММ
                var i = info[code] ?? Info()
                i.name = cells[1].isEmpty ? i.name : cells[1]
                i.currency = cells[4]
                i.price = number(cells[5]) ?? i.price
                i.date = almaty.date(from: cells[7]) ?? i.date
                i.cls = Int(cells[8])
                info[code] = i
                if !order.contains(code) { order.append(code) }
            }
        }

        var out: [String: KaseQuote] = [:]
        let live = liveQuotes(html)
        for code in order {
            let meta = info[code]
            let deal = deals[code]
            let real = live[code]
            let htmlLast = deal?.price
            // Таблица отстаёт на одну сделку, но её Chg% — дневное изменение
            // от прошлого закрытия. Восстанавливаем закрытие и считаем день от живой цены.
            let prevClose: Double? = {
                guard let last = htmlLast, let chg = deal?.chg, chg > -100 else { return nil }
                return last / (1 + chg / 100)
            }()
            guard let price = real?.price ?? htmlLast ?? meta?.price else { continue }
            let dayChg: Double? = {
                guard let prevClose, prevClose > 0 else { return deal?.chg }
                return (price / prevClose - 1) * 100
            }()
            out[code] = KaseQuote(code: code,
                                  name: meta?.name,
                                  currency: meta?.currency ?? "KZT",
                                  price: price,
                                  dayChg: dayChg,
                                  date: real?.time ?? meta?.date,
                                  turnover: deal?.turnover,
                                  deals: deal?.deals,
                                  liquidityClass: meta?.cls)
        }
        return out
    }

    /// Строки всех таблиц: каждая — список текстов ячеек.
    private static func rows(_ html: String) -> [[String]] {
        var out: [[String]] = []
        for body in matches(html, #"<tbody[^>]*>([\s\S]*?)</tbody>"#) {
            for tr in matches(body, #"<tr[^>]*>([\s\S]*?)</tr>"#) {
                let cells = matches(tr, #"<td[^>]*>([\s\S]*?)</td>"#).map(text)
                if !cells.isEmpty { out.append(cells) }
            }
        }
        return out
    }

    private static func matches(_ s: String, _ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
    }

    /// Текст ячейки без тегов, с раскрытыми HTML-сущностями.
    private static func text(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&#160;": " ", "&amp;": "&", "&quot;": "\"",
                        "&lt;": "<", "&gt;": ">", "&minus;": "−"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        if let re = try? NSRegularExpression(pattern: #"&#x([0-9A-Fa-f]+);|&#([0-9]+);"#) {
            let ns = NSMutableString(string: s)
            let found = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in found.reversed() {
                let hex = ns.substring(with: m.range(at: 1))
                let dec = ns.substring(with: m.range(at: 2))
                let scalar = UInt32(hex.isEmpty ? dec : hex, radix: hex.isEmpty ? 10 : 16)
                let replacement = scalar.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
                ns.replaceCharacters(in: m.range, with: replacement)
            }
            s = ns as String
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// «25 599,77» → 25599.77, «+2,18» → 2.18, «–» → nil.
    static func number(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "+", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let v = Double(cleaned), v.isFinite else { return nil }
        return v
    }
}

extension KaseQuote {
    /// Ликвидность по данным биржи: официальный класс KASE плюс оборот за сессию.
    /// nil — биржа не дала ни класса, ни оборота: ликвидность неизвестна, а не «очень низкая».
    var liquidity: Liquidity? {
        guard liquidityClass != nil || turnover != nil else { return nil }
        let level = liquidityClass.map(Liquidity.kaseLevel)
            ?? Liquidity.level(turnover: turnover, currency: currency)
        return Liquidity(level: level, turnover: turnover, currency: currency,
                         deals: deals, kaseClass: liquidityClass,
                         tradedDays: nil, totalDays: nil)
    }
}

extension Snapshot {
    /// Биржевая цена KASE вместо цены с Yahoo.
    ///
    /// Цена и дневное изменение берутся с биржи, а уровни (SMA, 52-нед. максимум,
    /// ряды для графика) масштабируются к локальной цене — так подписи в сигналах
    /// остаются в тенге. Процентные метрики (просадка, RSI, отклонение от SMA200)
    /// от масштаба не зависят.
    func applying(_ q: KaseQuote) -> Snapshot {
        let factor = price > 0 ? q.price / price : 1
        func scaled(_ v: Double?) -> Double? { v.map { $0 * factor } }
        let chg = q.dayChg ?? dayChg
        let prev = 1 + chg / 100
        return Snapshot(
            ticker: ticker,
            lastDate: q.date ?? lastDate,
            price: q.price,
            dayChg: chg,
            dayAbs: prev > 0 ? q.price - q.price / prev : dayAbs * factor,
            weekChg: weekChg,
            monthChg: monthChg,
            chgYear: chgYear,
            chgAll: chgAll,
            high52w: high52w * factor,
            drawdown: drawdown,
            sma50: scaled(sma50),
            sma200: scaled(sma200),
            rsi: rsi,
            volRatio: volRatio,
            volatility: volatility,
            goldenCrossRecent: goldenCrossRecent,
            deathCrossRecent: deathCrossRecent,
            crossedBelowSMA200Recent: crossedBelowSMA200Recent,
            dates: dates,
            closes: closes.map { $0 * factor },
            sma50Series: sma50Series.map(scaled),
            sma200Series: sma200Series.map(scaled),
            candles: candles.map {
                Candle(date: $0.date,
                       open: $0.open * factor,
                       high: $0.high * factor,
                       low: $0.low * factor,
                       close: $0.close * factor)
            },
            historyCandles: historyCandles.map {
                Candle(date: $0.date,
                       open: $0.open * factor,
                       high: $0.high * factor,
                       low: $0.low * factor,
                       close: $0.close * factor)
            },
            liquidity: q.liquidity
        )
    }
}

extension TA {
    /// Снимок только из биржевой котировки — для бумаг, которые торгуются лишь на KASE
    /// и не имеют истории на Yahoo. Работают сигналы о цене и дневном движении,
    /// индикаторы (SMA, RSI, просадка) недоступны и показываются как «—».
    static func snapshot(ticker: String, quote q: KaseQuote) -> Snapshot {
        let chg = q.dayChg ?? 0
        let prev = 1 + chg / 100
        let date = q.date ?? Date()
        return Snapshot(
            ticker: ticker,
            lastDate: date,
            price: q.price,
            dayChg: chg,
            dayAbs: prev > 0 ? q.price - q.price / prev : 0,
            weekChg: nil,
            monthChg: nil,
            chgYear: nil,
            chgAll: nil,
            high52w: q.price,
            drawdown: 0,
            sma50: nil,
            sma200: nil,
            rsi: nil,
            volRatio: nil,
            volatility: nil,
            goldenCrossRecent: false,
            deathCrossRecent: false,
            crossedBelowSMA200Recent: false,
            dates: [date],
            closes: [q.price],
            sma50Series: [nil],
            sma200Series: [nil],
            candles: [Candle(date: date, open: q.price, high: q.price, low: q.price, close: q.price)],
            historyCandles: [Candle(date: date, open: q.price, high: q.price, low: q.price, close: q.price)],
            liquidity: q.liquidity
        )
    }
}
