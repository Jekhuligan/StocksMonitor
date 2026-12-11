import Foundation

/// Новости для бумаг KASE: официальные сообщения биржи и подборка Google News
/// по названию компании. Yahoo Finance по казахстанским тикерам почти ничего
/// не отдаёт, поэтому без этих источников карточка оставалась без новостей.
enum KazakhNews {
    /// KASE-тикер → как искать компанию. Первый запрос — основной,
    /// второй нужен, если по первому нашлось слишком мало.
    private static let aliases: [String: [String]] = [
        "KZAP": ["Казатомпром", "Kazatomprom"],
        "HSBK": ["Halyk Bank", "Халык Банк"],
        "AIRA": ["Air Astana", "Эйр Астана"],
        "KSPI": ["Kaspi.kz", "Каспи"],
        "FRHC": ["Freedom Holding", "Фридом Финанс"],
        "FRHC_KZ": ["Freedom Holding", "Фридом Финанс"],
        "FFIN": ["Фридом Финанс", "Freedom Finance"],
        "KEGC": ["KEGOC", "КЕГОК"],
        "KMGZ": ["КазМунайГаз", "KazMunayGas"],
        "KZTK": ["Казахтелеком", "Kazakhtelecom"],
        "KZTO": ["КазТрансОйл", "KazTransOil"],
        "CCBN": ["Банк ЦентрКредит", "CenterCredit"],
        "ASBN": ["ForteBank", "ФортеБанк"],
        "KCEL": ["Kcell", "Кселл"],
        "RAHT": ["ЛОТТЕ Рахат", "Rakhat"],
        "MMGZ": ["Мангистаумунайгаз", "Mangistaumunaigaz"],
        "KZAZ": ["КазАзот", "KazAzot"],
        "SHUP": ["Шубарколь Премиум", "Shubarkol"],
        "KZHR": ["Каражыра", "Karazhyra"],
        "SHZN": ["ШалкияЦинк", "ShalkiyaZinc"],
        "KSNF": ["Каспий нефть", "Caspian Oil"],
        "ALMS": ["АК Алтыналмас", "Altynalmas"],
        "KMGD": ["KM GOLD", "KM Gold"],
        "BAST": ["БАСТ", "BAST"],
        "CORE_KZ": ["Solidcore Resources", "Solidcore"],
        "GB_ALTN": ["AltynGold", "Altyn Gold"],
        "NRBN": ["Нурбанк", "Nurbank"],
    ]

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 30
        c.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
            "Accept-Language": "ru",
        ]
        return URLSession(configuration: c)
    }()

    private static let kaseNewsURL = URL(string: "https://kase.kz/ru/news/")!

    private static let rssDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    private static let kaseDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Almaty")
        f.dateFormat = "dd.MM.yy HH:mm"
        return f
    }()

    /// Небольшой кэш, чтобы переоткрытие карточки не дёргало ленту заново.
    private static let cacheLock = NSLock()
    private static var cache: [String: (date: Date, items: [NewsItem])] = [:]
    private static let cacheTTL: TimeInterval = 10 * 60

    /// Все казахстанские новости по бумаге: KASE + Google News, без повторов.
    static func news(for item: StockItem) async -> [NewsItem] {
        guard item.exchange == .kase else { return [] }
        let key = item.ticker.uppercased()
        let cached: [NewsItem]? = cacheLock.withLock {
            if let entry = cache[key], Date().timeIntervalSince(entry.date) < cacheTTL {
                return entry.items
            }
            return nil
        }
        if let cached { return cached }

        let queries = searchQueries(for: item)
        async let official = kaseNews(for: item)
        var all = await official
        if let query = queries.first {
            all += await googleNews(query)
        }

        // Если по основному названию почти ничего нет, пробуем второй вариант
        // (например, русское название после английского).
        if all.count < 4, queries.count > 1 {
            all += await googleNews(queries[1])
        }

        let result = merge(all, limit: 8, prioritizing: keywords(for: item))
        cacheLock.withLock {
            if cache.count > 50 { cache.removeAll() }
            cache[key] = (Date(), result)
        }
        return result
    }

    /// Объединение новостей из разных источников: сначала те, где прямо названа
    /// компания, потом остальные свежие; без повторов.
    static func merge(_ items: [NewsItem], limit: Int, prioritizing keywords: [String] = []) -> [NewsItem] {
        let cutoff = Date().addingTimeInterval(-180 * 86_400)
        var seen = Set<String>()
        let filtered = items
            .filter { $0.publisher == "KASE" || $0.date >= cutoff }
            .filter { seen.insert(normalizedTitle($0.title)).inserted }
        let direct = filtered.filter { matches($0.title, keywords: keywords) }
        let rest = filtered.filter { !matches($0.title, keywords: keywords) }
        return (direct.sorted { $0.date > $1.date } + rest.sorted { $0.date > $1.date })
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Источники

    /// Официальные новости KASE: дивиденды, листинг, собрания акционеров.
    /// На странице всего 10 последних сообщений, поэтому фильтруем по компании.
    private static func kaseNews(for item: StockItem) async -> [NewsItem] {
        var req = URLRequest(url: kaseNewsURL)
        req.setValue("ru", forHTTPHeaderField: "Accept-Language")
        guard let (data, _) = try? await session.data(for: req),
              let html = String(data: data, encoding: .utf8) else { return [] }
        return parseKaseNews(html, item: item)
    }

    private static func parseKaseNews(_ html: String, item: StockItem) -> [NewsItem] {
        let pattern = #"class="date-time">\s*([0-9]{2}\.[0-9]{2}\.[0-9]{2} [0-9]{2}:[0-9]{2}).*?href="(/ru/information/news/show/[0-9]+)"[^>]*>\s*<span[^>]*>(.*?)</span>"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = html as NSString
        let keywords = keywords(for: item)
        var out: [NewsItem] = []

        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let dateRaw = ns.substring(with: m.range(at: 1))
            let path = ns.substring(with: m.range(at: 2))
            let title = cleanXML(ns.substring(with: m.range(at: 3)))
            guard !title.isEmpty, matches(title, keywords: keywords) else { continue }
            out.append(NewsItem(
                title: title,
                publisher: "KASE",
                date: kaseDateFormatter.date(from: dateRaw) ?? Date(),
                link: URL(string: "https://kase.kz\(path)")
            ))
        }
        return out
    }

    /// Google News по компании: в выдачу попадают Kursiv, Kapital, TengriNews,
    /// Kazinform, Forbes Kazakhstan и другие местные издания.
    private static func googleNews(_ query: String) async -> [NewsItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty,
              var c = URLComponents(string: "https://news.google.com/rss/search") else { return [] }
        c.queryItems = [
            .init(name: "q", value: q),
            .init(name: "hl", value: "ru"),
            .init(name: "gl", value: "KZ"),
            .init(name: "ceid", value: "KZ:ru"),
        ]
        guard let url = c.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await session.data(for: req),
              let xml = String(data: data, encoding: .utf8) else { return [] }
        return parseRSS(xml)
    }

    // MARK: - Разбор RSS

    private static func parseRSS(_ xml: String) -> [NewsItem] {
        let blocks = matches(xml, #"<item>([\s\S]*?)</item>"#)
        return blocks.compactMap { block in
            guard let titleRaw = first(block, #"<title>([\s\S]*?)</title>"#) else { return nil }
            var title = cleanXML(titleRaw)
            let publisher = first(block, #"<source[^>]*>([\s\S]*?)</source>"#).map(cleanXML) ?? ""
            if !publisher.isEmpty, title.hasSuffix(" - \(publisher)") {
                title = String(title.dropLast(publisher.count + 3))
            }
            let linkRaw = first(block, #"<link>([\s\S]*?)</link>"#).map(cleanXML) ?? ""
            let dateRaw = first(block, #"<pubDate>([\s\S]*?)</pubDate>"#)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let date = dateRaw.flatMap { rssDateFormatter.date(from: $0) } ?? Date()
            guard !title.isEmpty else { return nil }
            return NewsItem(
                title: title,
                publisher: publisher,
                date: date,
                link: URL(string: linkRaw)
            )
        }
    }

    // MARK: - Поисковые названия

    private static func baseTicker(_ ticker: String) -> String {
        let t = ticker.uppercased()
        if aliases[t] != nil { return t }
        for suffix in ["P6", "P", "D"] where t.hasSuffix(suffix) {
            let base = String(t.dropLast(suffix.count))
            if aliases[base] != nil { return base }
        }
        return t
    }

    private static func searchQueries(for item: StockItem) -> [String] {
        var list = aliases[baseTicker(item.ticker)] ?? []
        if !item.name.isEmpty { list.append(item.name) }
        if list.isEmpty, item.ticker.count >= 4 { list.append(item.ticker) }
        return unique(list)
    }

    static func keywords(for item: StockItem) -> [String] {
        var list = searchQueries(for: item)
        if item.ticker.count >= 4 { list.append(item.ticker) }
        return unique(list)
    }

    private static func unique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.compactMap { raw in
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, seen.insert(s.lowercased()).inserted else { return nil }
            return s
        }
    }

    private static func matches(_ text: String, keywords: [String]) -> Bool {
        let haystack = normalizedTitle(text)
        return keywords.contains { keyword in
            let needle = normalizedTitle(keyword)
            return needle.count >= 3 && haystack.contains(needle)
        }
    }

    private static func normalizedTitle(_ title: String) -> String {
        title.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    // MARK: - Текст и сущности

    private static func matches(_ s: String, _ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
    }

    private static func first(_ s: String, _ pattern: String) -> String? {
        matches(s, pattern).first
    }

    private static func cleanXML(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("<![CDATA["), s.hasSuffix("]]>") {
            s = String(s.dropFirst(9).dropLast(3))
        }
        s = decodeEntities(s)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ raw: String) -> String {
        var s = raw
        let named = [
            "&nbsp;": " ", "&#160;": " ", "&amp;": "&", "&quot;": "\"", "&apos;": "'",
            "&lt;": "<", "&gt;": ">", "&mdash;": "—", "&ndash;": "–",
            "&laquo;": "«", "&raquo;": "»", "&hellip;": "…",
        ]
        for (k, v) in named { s = s.replacingOccurrences(of: k, with: v) }
        if let re = try? NSRegularExpression(pattern: #"&#x([0-9A-Fa-f]+);|&#([0-9]+);"#) {
            let ns = NSMutableString(string: s)
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                let hex = ns.substring(with: m.range(at: 1))
                let dec = ns.substring(with: m.range(at: 2))
                let scalar = UInt32(hex.isEmpty ? dec : hex, radix: hex.isEmpty ? 10 : 16)
                let replacement = scalar.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
                ns.replaceCharacters(in: m.range, with: replacement)
            }
            s = ns as String
        }
        return s
    }
}
