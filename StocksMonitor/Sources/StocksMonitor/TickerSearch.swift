import Foundation

/// Подсказка в редакторе бумаги: тикер, название и где он торгуется.
struct TickerSuggestion: Identifiable, Hashable {
    let ticker: String
    let name: String
    let detail: String
    var id: String { ticker }
}

/// Поиск тикеров для автодополнения при добавлении бумаги.
enum TickerSearch {
    private struct Response: Decodable {
        let quotes: [Quote]?
        let news: [News]?
    }

    private struct Quote: Decodable {
        let symbol: String?
        let shortname: String?
        let longname: String?
        let exchDisp: String?
        let quoteType: String?
        let sector: String?
        let score: Double?
    }

    private struct News: Decodable {
        let title: String?
        let publisher: String?
        let link: String?
        let providerPublishTime: Double?
    }

    private static let allowedTypes: Set<String> = ["EQUITY", "ETF", "MUTUALFUND", "INDEX"]

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"]
        return URLSession(configuration: c)
    }()

    /// Поиск на Yahoo Finance по названию или тикеру.
    static func yahoo(_ query: String) async -> [TickerSuggestion] {
        let r = await search(query, newsCount: 0)
        var seen = Set<String>()
        return (r.quotes ?? [])
            .filter { q in
                guard let type = q.quoteType, let symbol = q.symbol else { return false }
                return allowedTypes.contains(type) && !symbol.isEmpty
            }
            .sorted { ($0.score ?? 0) > ($1.score ?? 0) }
            .compactMap { q in
                guard let symbol = q.symbol, seen.insert(symbol).inserted else { return nil }
                return TickerSuggestion(
                    ticker: symbol,
                    name: q.longname ?? q.shortname ?? symbol,
                    detail: [q.quoteType, q.exchDisp].compactMap { $0 }.joined(separator: " · ")
                )
            }
    }

    /// Сектор и свежие новости по бумаге — чтобы объяснить, почему она движется.
    /// Для бумаг KASE к новостям Yahoo добавляются KASE и казахстанские издания.
    static func info(for ticker: String, item: StockItem? = nil, newsCount: Int = 6) async -> TickerInfo {
        let r = await search(ticker, newsCount: newsCount)
        let sector = (r.quotes ?? []).first { $0.symbol?.uppercased() == ticker.uppercased() }?.sector
        var news = (r.news ?? []).compactMap { n -> NewsItem? in
            guard let title = n.title, !title.isEmpty else { return nil }
            return NewsItem(title: title,
                            publisher: n.publisher ?? "",
                            date: n.providerPublishTime.map { Date(timeIntervalSince1970: $0) } ?? Date(),
                            link: n.link.flatMap(URL.init(string:)))
        }
        if let item, item.exchange == .kase {
            news += await KazakhNews.news(for: item)
            return TickerInfo(sector: sector,
                              news: KazakhNews.merge(news, limit: max(newsCount, 8),
                                                     prioritizing: KazakhNews.keywords(for: item)))
        }
        return TickerInfo(sector: sector, news: KazakhNews.merge(news, limit: max(newsCount, 8)))
    }

    /// Сектор и тип бумаги (акция или фонд) — для риска портфеля.
    /// nil — Yahoo не ответил; повторим при следующей проверке.
    static func profile(for ticker: String) async -> TickerProfile? {
        let r = await search(ticker, newsCount: 0)
        guard let quotes = r.quotes else { return nil }
        let q = quotes.first { $0.symbol?.uppercased() == ticker.uppercased() }
        return TickerProfile(sector: q?.sector, isFund: ["ETF", "MUTUALFUND"].contains(q?.quoteType ?? ""))
    }

    private static func search(_ query: String, newsCount: Int) async -> Response {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Response(quotes: nil, news: nil) }
        guard var c = URLComponents(string: "https://query1.finance.yahoo.com/v1/finance/search") else {
            return Response(quotes: nil, news: nil)
        }
        c.queryItems = [
            .init(name: "q", value: q),
            .init(name: "quotesCount", value: "15"),
            .init(name: "newsCount", value: String(newsCount)),
            .init(name: "listsCount", value: "0"),
            .init(name: "enableFuzzyQuery", value: "false"),
        ]
        guard let url = c.url,
              let (data, _) = try? await session.data(from: url),
              let r = try? JSONDecoder().decode(Response.self, from: data) else {
            return Response(quotes: nil, news: nil)
        }
        return r
    }
}

/// Новость по бумаге.
struct NewsItem: Identifiable, Hashable {
    let title: String
    let publisher: String
    let date: Date
    let link: URL?
    var id: String { title + "|" + date.timeIntervalSince1970.description }
}

/// Сектор и тип бумаги.
struct TickerProfile: Hashable {
    let sector: String?
    let isFund: Bool
}

/// Что удалось узнать о бумаге для объяснения движения.
struct TickerInfo {
    let sector: String?
    let news: [NewsItem]
}
