import Foundation
import SwiftUI

// MARK: - Модели Claude

/// Список моделей для выбора в настройках. ID — официальные алиасы Anthropic;
/// если Anthropic выпустит новую модель, её можно добавить сюда одной строкой.
enum AIModels {
    struct Choice: Identifiable, Hashable {
        let id: String
        let title: String
    }

    static let defaultID = "claude-sonnet-5-5"

    static let choices: [Choice] = [
        .init(id: "claude-sonnet-5-5", title: "Claude Sonnet 5.5 — баланс скорости и ума (рекомендуется)"),
        .init(id: "claude-opus-5-5", title: "Claude Opus 5.5 — более глубокий анализ"),
        .init(id: "claude-haiku-5-5", title: "Claude Haiku 5.5 — самый быстрый и дешёвый"),
        .init(id: "claude-fable-5-2", title: "Claude Fable 5.2 — максимум для сложных разборов"),
    ]

    static func shortTitle(_ id: String) -> String {
        guard let choice = choices.first(where: { $0.id == id }) else { return id }
        return choice.title.components(separatedBy: " —").first ?? choice.title
    }
}

// MARK: - Заключение

/// Готовое заключение AI по бумаге. Хранится в state.json и не удаляется
/// при проверках рынка — только заменяется новым явным запросом.
struct AIAdvice: Codable, Hashable {
    enum Verdict: String, Codable, CaseIterable {
        case buy, hold, sell
    }

    /// Главный практический вывод: стоит ли брать бумагу сейчас и на каком горизонте.
    enum Opportunity: String, Codable, CaseIterable {
        case long, short, both, none
    }

    var ticker: String
    var section: Area
    var verdict: Verdict
    /// Можно ли взять бумагу сейчас: в долгосрок, только краткосрочно,
    /// и так и так, или лучше не брать. Необязателен для старых заключений.
    var opportunity: Opportunity?
    var summary: String
    /// Краткосрочный прогноз: 2 недели – 3 месяца.
    var shortForecast: String?
    /// Долгосрочный прогноз: 3–6 месяцев. Имя поля оставлено прежним,
    /// чтобы старые сохранённые заключения продолжали читаться.
    var forecast: String?
    var reasons: [String]
    var risks: [String]
    var date: Date
    var model: String
    /// Цена на момент запроса — чтобы по сохранившемуся заключению было видно,
    /// на каких данных оно делалось.
    var price: Double?
    var currency: String?

    var id: String { "\(section.rawValue)|\(ticker)" }
}

extension AIAdvice.Verdict {
    func title(for section: Area) -> String {
        switch self {
        case .buy: section == .portfolio ? "Докупать" : "Покупать"
        case .hold: section == .portfolio ? "Держать" : "Ждать"
        case .sell: section == .portfolio ? "Продавать" : "Не покупать"
        }
    }

    var color: Color {
        switch self {
        case .buy: Palette.up
        case .hold: Kind.risk.color
        case .sell: Palette.down
        }
    }

    var symbol: String {
        switch self {
        case .buy: "arrow.up.circle.fill"
        case .hold: "pause.circle.fill"
        case .sell: "arrow.down.circle.fill"
        }
    }
}

extension AIAdvice.Opportunity {
    func title(for section: Area) -> String {
        switch self {
        case .long: section == .portfolio ? "Можно докупать в долгосрок" : "Можно брать в долгосрок"
        case .short: "Можно взять краткосрочно"
        case .both: section == .portfolio ? "Можно докупать: долгосрок и краткосрок"
                                  : "Можно и в долгосрок, и краткосрочно"
        case .none: section == .portfolio ? "Лучше не докупать" : "Лучше не брать"
        }
    }

    func detail(for section: Area) -> String {
        switch self {
        case .long:
            return "Есть основания держать 3–6+ месяцев. Краткосрочная сделка при этом не обязательна."
        case .short:
            return "Только тактическая идея на 2 недели–3 месяца: небольшой размер позиции и строгий риск-контроль."
        case .both:
            return "Подходит и для долгосрока, и для краткосрочной сделки — но риск и размер позиции всё равно важны."
        case .none:
            return section == .portfolio
                ? "Новых покупок лучше не делать: преимущества нет или риск слишком высок."
                : "Лучше пройти мимо: преимущества нет или риск слишком высок."
        }
    }

    var color: Color {
        switch self {
        case .long: Palette.up
        case .short: Kind.risk.color
        case .both: .teal
        case .none: Palette.down
        }
    }

    var symbol: String {
        switch self {
        case .long: "arrow.up.forward.circle.fill"
        case .short: "bolt.circle.fill"
        case .both: "arrow.up.and.down.circle.fill"
        case .none: "xmark.circle.fill"
        }
    }

    /// Разбор значения из ответа модели в свободной форме.
    static func parse(_ raw: String?) -> AIAdvice.Opportunity? {
        guard let raw else { return nil }
        let s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let exact = AIAdvice.Opportunity(rawValue: s) { return exact }
        if s.contains("не брать") || s.contains("не докупать") || s.contains("avoid") || s.contains("none") {
            return AIAdvice.Opportunity.none
        }
        if s.contains("both") || s.contains("оба") || (s.contains("долг") && s.contains("кратк")) {
            return .both
        }
        if s.contains("short") || s.contains("кратк") { return .short }
        if s.contains("long") || s.contains("долг") { return .long }
        return nil
    }
}

// MARK: - Ошибки

enum AIError: LocalizedError {
    case missingKey
    case badResponse
    case empty
    case network(String)
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Добавьте API-ключ Claude в Настройках."
        case .badResponse:
            return "Anthropic вернул неожиданный ответ. Попробуйте ещё раз."
        case .empty:
            return "Claude вернул пустой ответ. Попробуйте ещё раз."
        case .network(let message):
            return "Нет связи с Anthropic: \(message)"
        case .server(let code, let message):
            switch code {
            case 401:
                return "Ключ не принят Anthropic (401). Проверьте API-ключ в Настройках."
            case 403:
                return "Доступ запрещён (403). Проверьте права и баланс ключа."
            case 404:
                return "Модель не найдена (404). Выберите другую модель в Настройках."
            case 429:
                return "Слишком много запросов (429). Попробуйте через минуту."
            case 500...599:
                return "Ошибка на стороне Anthropic (\(code)). Попробуйте позже."
            default:
                return "Anthropic: \(code)\(message.isEmpty ? "" : " — \(message)")"
            }
        }
    }
}

// MARK: - Клиент Anthropic

enum ClaudeClient {
    private struct Message: Encodable {
        let role: String
        let content: String
    }

    private struct Request: Encodable {
        let model: String
        let max_tokens: Int
        let system: String?
        let messages: [Message]
    }

    private struct Block: Decodable {
        let type: String
        let text: String?
    }

    private struct Response: Decodable {
        let content: [Block]
    }

    private struct APIErrorBody: Decodable {
        struct Detail: Decodable {
            let type: String?
            let message: String?
        }
        let error: Detail?
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 90
        c.timeoutIntervalForResource = 120
        c.httpAdditionalHeaders = ["User-Agent": "StocksMonitor/1.0 (macOS)"]
        return URLSession(configuration: c)
    }()

    static func complete(apiKey: String,
                         model: String,
                         system: String?,
                         prompt: String,
                         maxTokens: Int = 8192) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIError.missingKey }
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty,
              let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            throw AIError.badResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONEncoder().encode(Request(
            model: model,
            max_tokens: maxTokens,
            system: system,
            messages: [Message(role: "user", content: prompt)]
        ))

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw AIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(APIErrorBody.self, from: data))?.error?.message ?? ""
            throw AIError.server(http.statusCode, detail)
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw AIError.badResponse
        }
        let text = decoded.content
            .compactMap { $0.type == "text" ? $0.text : nil }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIError.empty }
        return text
    }
}

// MARK: - Разбор ответа

extension AIAdvice {
    private struct RawReply: Decodable {
        let verdict: String?
        let opportunity: String?
        let summary: String?
        let shortForecast: String?
        let longForecast: String?
        /// Старое поле: до разделения прогнозов было одно, на 3–6 месяцев.
        let forecast: String?
        let reasons: [String]?
        let risks: [String]?

        private enum CodingKeys: String, CodingKey {
            case verdict, opportunity, summary, forecast, reasons, risks
            case shortForecast = "short_forecast"
            case longForecast = "long_forecast"
        }
    }

    static func parse(_ text: String,
                      ticker: String,
                      section: Area,
                      price: Double?,
                      currency: String?,
                      model: String) -> AIAdvice {
        if let raw = decodeJSON(from: text) {
            return AIAdvice(
                ticker: ticker,
                section: section,
                verdict: verdict(from: raw.verdict),
                opportunity: Opportunity.parse(raw.opportunity),
                summary: clean(raw.summary) ?? text,
                shortForecast: clean(raw.shortForecast),
                forecast: clean(raw.longForecast) ?? clean(raw.forecast),
                reasons: cleanList(raw.reasons),
                risks: cleanList(raw.risks),
                date: Date(),
                model: model,
                price: price,
                currency: currency
            )
        }
        // Модель иногда отвечает текстом — не теряем заключение, показываем ответ как есть.
        return AIAdvice(
            ticker: ticker,
            section: section,
            verdict: verdict(from: text),
            opportunity: nil,
            summary: text.trimmingCharacters(in: .whitespacesAndNewlines),
            shortForecast: nil,
            forecast: nil,
            reasons: [],
            risks: [],
            date: Date(),
            model: model,
            price: price,
            currency: currency
        )
    }

    /// Достаёт JSON даже если модель обернула его в ```json … ```.
    private static func decodeJSON(from text: String) -> RawReply? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else { return nil }
        let json = String(text[start...end])
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(RawReply.self, from: data)
    }

    private static func verdict(from raw: String?) -> Verdict {
        let s = (raw ?? "").lowercased()
        if let exact = Verdict(rawValue: s.trimmingCharacters(in: .whitespacesAndNewlines)) { return exact }
        if s.contains("не покупать") || s.contains("не стоит покупать") { return .hold }
        if s.contains("sell") || s.contains("прода") || s.contains("выход") || s.contains("сократ") {
            return .sell
        }
        if s.contains("buy") || s.contains("покуп") || s.contains("докупа") { return .buy }
        return .hold
    }

    private static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func cleanList(_ items: [String]?) -> [String] {
        var seen = Set<String>()
        return (items ?? []).compactMap { item in
            var s = item.trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in ["- ", "• ", "— "] where s.hasPrefix(prefix) {
                s.removeFirst(prefix.count)
            }
            guard !s.isEmpty, seen.insert(s).inserted else { return nil }
            return s
        }
        .prefix(6)
        .map { $0 }
    }
}

// MARK: - Промпт

enum AIPrompt {
    static let system = """
    Ты — спокойный, консервативный инвестиционный аналитик. Твой читатель — частный \
    долгосрочный инвестор, а не трейдер: он держит бумаги месяцами и годами, не \
    использует плечо и не пытается угадать каждый день.

    Задача: по данным приложения решить, стоит ли брать бумагу сейчас — в долгосрок, \
    только краткосрочно, и так и так, или лучше не брать. Дополнительно дай \
    техническую оценку: покупать, держать или продавать.
    Смысл заключения зависит от раздела:
    - «Портфель»: у пользователя уже есть позиция. «Покупать» = докупать, \
    «Держать» = оставить как есть, «Продавать» = сократить или выйти.
    - «К покупке»: позиции нет. «Покупать» = открыть позицию, «Держать» = пока \
    не покупать и наблюдать, «Продавать» = не покупать / обходить стороной.
    opportunity — главный практический вывод, можно ли взять бумагу сейчас:
    - long — можно брать (или докупать) в долгосрок, есть основания держать 3–6+ месяцев;
    - short — только краткосрочная идея на 2 недели–3 месяца, для долгосрока причина слабая;
    - both — подходит и для долгосрока, и для краткосрока;
    - none — лучше не брать вообще: преимущества нет или риск слишком высок.
    Если сомневаешься — none. opportunity и verdict не должны противоречить: \
    none не сочетается с buy.

    Правила:
    - Опирайся только на данные ниже. Не выдумывай новости, цифры, отчётность и события.
    - Если данных мало или они противоречивы, скажи это прямо и выбери «Держать».
    - Учитывай всё сразу: тренд, RSI, просадку, волатильность, ликвидность, \
    светофоры входа и выхода, сигналы приложения, новости, размер и долю позиции, \
    риск концентрации.
    - Не обещай доходность и не давай гарантий. Это разбор данных, а не \
    индивидуальная инвестиционная рекомендация.
    - Дай два прогноза: short_forecast — на 2 недели–3 месяца (техника, новости, \
    ближайшие события), long_forecast — на 3–6 месяцев (тренд, фундаментальные \
    факторы, сектор). В каждом 1–2 предложения: что вероятнее всего будет с \
    компанией и бумагой и при каких условиях. Прогнозы не должны дублировать друг \
    друга. Без обещаний и точных целей по цене; используй «вероятно», «скорее всего».
    - Пиши по-русски, простыми словами, без биржевого жаргона без пояснений.

    Ответь ТОЛЬКО валидным JSON без markdown и без текста вокруг:
    {"verdict":"buy|hold|sell","opportunity":"long|short|both|none","summary":"2–4 предложения","short_forecast":"1–2 предложения: что вероятнее всего будет через 2 недели–3 месяца","long_forecast":"1–2 предложения: что вероятнее всего будет через 3–6 месяцев","reasons":["2–5 пунктов за"],"risks":["1–4 пункта риска"]}
    """

    static func make(row: StockRow,
                     market: Snapshot?,
                     vix: Snapshot?,
                     sector: Snapshot?,
                     sectorName: String?,
                     news: [NewsItem],
                     thresholds: Thresholds,
                     portfolioShare: Double?) -> String {
        let s = row.snap
        var lines: [String] = []

        lines.append("Дата запроса: \(Date().formatted(date: .long, time: .shortened))")
        lines.append("Раздел: \(row.section.title)\(row.section == .portfolio ? " — у пользователя есть позиция" : " — позиции нет, выбирает точку входа")")
        let quote = row.quoteCurrency ?? row.item.exchange.currency
        lines.append("Бумага: \(row.displayName) (\(row.item.ticker)), биржа \(row.item.exchange.title), котировка в \(quote)")
        if let p = row.live?.shownPrice ?? s?.price {
            lines.append("Цена: \(Fmt.money(p, quote))")
        }
        if let display = row.currency, display != quote, let p = row.displayPrice {
            lines.append("Цена в валюте отображения (\(display)): \(Fmt.money(p, display))")
        }
        if let m = market {
            lines.append("Рынок (\(m.ticker)): за месяц \(pct(m.change(22))), за 3 месяца \(pct(m.change(63)))")
        }
        if let vix {
            lines.append("VIX: \(num(vix.price, 1))")
        }
        if let sectorName {
            let change = sector?.change(22).map { "за месяц \(pct($0))" } ?? "динамика неизвестна"
            lines.append("Сектор: \(sectorName), \(change)")
        }

        if let s {
            lines.append("")
            lines.append("Изменение цены: день \(pct(s.dayChg)), неделя \(pct(s.weekChg)), месяц \(pct(s.change(22))), год \(pct(s.chgYear)), всё время \(pct(s.chgAll))")
            lines.append("52-недельный максимум: \(num(s.high52w)); просадка от максимума: \(pct(s.drawdown))")
            lines.append("SMA50: \(num(s.sma50)); SMA200: \(num(s.sma200)); отклонение от SMA200: \(pct(s.aboveSMA200)); наклон SMA200 за месяц: \(pct(s.sma200Slope))")
            lines.append("RSI(14): \(num(s.rsi, 1)); объём к среднему: \(s.volRatio.map { String(format: "×%.1f", $0) } ?? "нет данных")")
            lines.append("Годовая волатильность: \(s.volatility.map { String(format: "%.0f%%", $0) } ?? "нет данных")\(s.volatilityBand.map { " (\($0.title))" } ?? "")")
            if let trend = s.trendSummary { lines.append("Тренд: \(trend)") }
            var crosses: [String] = []
            if s.goldenCrossRecent { crosses.append("недавний «золотой крест»") }
            if s.deathCrossRecent { crosses.append("недавний «крест смерти»") }
            if s.crossedBelowSMA200Recent { crosses.append("недавний пробой SMA200 вниз") }
            lines.append("События: \(crosses.isEmpty ? "нет" : crosses.joined(separator: ", "))")

            if let liq = s.liquidity {
                var parts = ["\(liq.level.title)"]
                if let turnover = liq.turnover {
                    parts.append("оборот \(Fmt.compactMoney(turnover, liq.currency)) в день")
                }
                if let deals = liq.deals { parts.append("сделок \(deals)") }
                if let cls = liq.kaseClass { parts.append("класс KASE \(cls)") }
                lines.append("Ликвидность: \(parts.joined(separator: ", "))")
            }

            if row.section == .portfolio {
                var pos: [String] = []
                if let shares = row.item.shares, shares > 0 { pos.append("количество \(Fmt.shares(shares)) шт") }
                if let avg = row.displayAvgPrice { pos.append("средняя цена покупки \(Fmt.money(avg, row.currency))") }
                if let cost = row.costValue { pos.append("вложено \(Fmt.money(cost, row.currency))") }
                if let value = row.livePositionValue ?? row.positionValue {
                    pos.append("стоимость сейчас \(Fmt.money(value, row.currency))")
                }
                if let pnl = row.livePnl ?? row.pnl { pos.append("P&L \(pct(pnl))") }
                if let abs = row.livePnlAbs ?? row.pnlAbs {
                    pos.append("P&L в деньгах \(Fmt.money(abs, row.currency, signed: true))")
                }
                if let share = portfolioShare { pos.append("доля в портфеле \(String(format: "%.1f%%", share))") }
                if !pos.isEmpty { lines.append("Позиция (в \(row.currency ?? "валюте отображения")): \(pos.joined(separator: ", "))") }
            } else if let target = row.item.targetPrice {
                lines.append("Целевая цена входа: \(Fmt.num(target)) \(quote)")
            }

            if let market, let r = ReasonEngine.breakdown(label: "месяц", bars: 22, stock: s, market: market, sector: sector) {
                var parts = ["рынок \(pp(r.market))"]
                if let sectorPart = r.sector { parts.append("сектор \(pp(sectorPart))") }
                parts.append("сама компания \(pp(r.company))")
                lines.append("Разложение месячного движения: \(parts.joined(separator: ", "))")
            }
        } else {
            lines.append("")
            lines.append("Технических данных нет: история торгов не загрузилась.")
        }

        lines.append("")
        lines.append("Сигналы приложения:")
        if row.signals.isEmpty {
            lines.append("- нет активных сигналов")
        } else {
            for signal in row.signals.prefix(12) {
                lines.append("- \(signal.kind.emoji) \(signal.title): \(signal.text)")
            }
        }

        if let s {
            let entry = EntryAdvice.evaluate(item: row.item, snap: s, thresholds: thresholds)
            lines.append("")
            lines.append("Светофор входа: \(entry.state.title). Выполнено \(entry.passed) из \(entry.active.count) условий.")
            if let blocker = entry.blocker { lines.append("Главное препятствие: \(blocker)") }
            let checks = entry.checks.map { "\($0.skipped ? "—" : ($0.passed ? "да" : "нет")) \($0.title)" }
            if !checks.isEmpty { lines.append("Условия входа: \(checks.joined(separator: "; "))") }

            if row.section == .portfolio {
                // Цена покупки может быть в другой валюте: для светофора выхода
                // пересчитываем её в валюту котировки, как это делает карточка.
                var exitItem = row.item
                if let avg = row.displayAvgPrice, row.quoteToDisplay != 0 {
                    exitItem.avgPrice = avg / row.quoteToDisplay
                }
                let exit = ExitAdvice.evaluate(item: exitItem, snap: s, thresholds: thresholds)
                lines.append("Светофор выхода: \(exit.state.title).")
                if exit.reasons.isEmpty {
                    lines.append("Причин сокращать или выходить нет.")
                } else {
                    lines.append("Причины: \(exit.reasons.map(\.title).joined(separator: "; "))")
                }
            }
        }

        lines.append("")
        lines.append("Новости (заголовки Yahoo Finance, KASE и казахстанских изданий через Google News, без полного текста):")
        if news.isEmpty {
            lines.append("- свежих новостей не нашлось")
        } else {
            for n in news.prefix(6) {
                let publisher = n.publisher.isEmpty ? "" : ", \(n.publisher)"
                lines.append("- \(n.date.formatted(date: .abbreviated, time: .omitted))\(publisher): \(n.title)")
            }
        }

        lines.append("")
        lines.append("Верни только JSON по схеме. В opportunity дай главный вывод — можно ли брать сейчас и на каком горизонте; в summary простыми словами объясни, почему именно такое решение; в short_forecast — прогноз на 2 недели–3 месяца; в long_forecast — прогноз на 3–6 месяцев; в reasons — что поддерживает решение, в risks — что может его отменить.")
        return lines.joined(separator: "\n")
    }

    private static func pct(_ v: Double?, _ digits: Int = 1) -> String {
        guard let v, v.isFinite else { return "нет данных" }
        return String(format: "%+.\(digits)f%%", v)
    }

    /// Процентные пункты — вклад в изменение, а не изменение цены.
    private static func pp(_ v: Double?, _ digits: Int = 1) -> String {
        guard let v, v.isFinite else { return "нет данных" }
        return String(format: "%+.\(digits)f п.п.", v)
    }

    private static func num(_ v: Double?, _ digits: Int = 2) -> String {
        guard let v, v.isFinite else { return "нет данных" }
        return String(format: "%.\(digits)f", v)
    }
}

// MARK: - Блок в карточке бумаги

/// Заключение AI в самом низу карточки. Запрос уходит только по кнопке,
/// готовый ответ хранится до следующего ручного запроса.
struct AIAdviceBlock: View {
    let row: StockRow
    let market: Snapshot?
    let sector: Snapshot?
    let sectorName: String?
    let news: [NewsItem]
    /// Сектор и новости ещё грузятся: отправлять запрос раньше не стоит.
    var loading = false

    @Environment(AppModel.self) private var model
    @State private var running = false
    @State private var error: String?

    private var advice: AIAdvice? { model.aiAdvice(for: row.item.ticker, section: row.section) }
    private var hasKey: Bool {
        !model.config.settings.ai.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if let advice {
                conclusion(advice)
                Text(advice.summary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)

                if let short = advice.shortForecast, !short.isEmpty {
                    forecastRow("Краткосрочный прогноз", "2 недели – 3 месяца",
                                icon: "clock", tint: Palette.price, text: short)
                }
                if let long = advice.forecast, !long.isEmpty {
                    forecastRow("Долгосрочный прогноз", "3–6 месяцев",
                                icon: "chart.line.uptrend.xyaxis", tint: .purple, text: long)
                }
                if advice.opportunity == nil
                    || (advice.shortForecast?.isEmpty ?? true)
                    || (advice.forecast?.isEmpty ?? true) {
                    Text("Не хватает части заключения — нажмите «Обновить заключение», чтобы получить вывод по горизонту и оба прогноза.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !advice.reasons.isEmpty {
                    points("Что поддерживает решение", advice.reasons,
                           icon: "checkmark.circle.fill", color: Palette.up)
                }
                if !advice.risks.isEmpty {
                    points("Что может отменить решение", advice.risks,
                           icon: "exclamationmark.triangle.fill", color: Kind.risk.color)
                }

                Text("Заключение от \(advice.date.formatted(date: .abbreviated, time: .shortened)) хранится до следующего запроса и само не обновляется. Данные могли устареть: это не индивидуальная инвестиционная рекомендация.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Соберём цифры, светофоры, сигналы и новости по этой бумаге и попросим Claude дать заключение: покупать, держать или продавать.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !hasKey {
                    Label("Сначала добавьте API-ключ Claude в Настройках.", systemImage: "key")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            HStack(spacing: 10) {
                if running {
                    ProgressView().controlSize(.small)
                    Text("Claude анализирует…").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button {
                        request()
                    } label: {
                        Label(advice == nil ? "Проанализировать" : "Обновить заключение",
                              systemImage: advice == nil ? "sparkles" : "arrow.clockwise")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.purple)
                    .controlSize(.large)
                    .disabled(!hasKey || loading)
                    .help(!hasKey ? "Добавьте API-ключ Claude в Настройках"
                                  : (loading ? "Дождитесь загрузки новостей" : "Отправить данные по бумаге в Claude"))
                    if loading {
                        ProgressView().controlSize(.small)
                        Text("Загружаем новости…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if let advice {
                    Text(AIModels.shortTitle(advice.model))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(.purple.opacity(0.06)), in: .rect(cornerRadius: 22))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(.purple)
            Text("Заключение AI").font(.headline)
            Text("Claude")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if let advice {
                Text(advice.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func conclusion(_ advice: AIAdvice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                if let opportunity = advice.opportunity {
                    Label(opportunity.title(for: advice.section), systemImage: opportunity.symbol)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(opportunity.color)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(opportunity.color.opacity(0.15), in: .capsule)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(advice.verdict.title(for: advice.section), systemImage: advice.verdict.symbol)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(advice.verdict.color)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(advice.verdict.color.opacity(0.15), in: .capsule)
                }
                Spacer(minLength: 0)
                if let price = advice.price, let currency = advice.currency {
                    Text("на момент запроса \(Fmt.money(price, currency))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 8) {
                if advice.opportunity != nil {
                    Label(advice.verdict.title(for: advice.section), systemImage: advice.verdict.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(advice.verdict.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(advice.verdict.color.opacity(0.12), in: .capsule)
                    Text("техническая оценка")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(advice.section == .portfolio ? "по текущей позиции" : "для входа")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let opportunity = advice.opportunity {
                Text(opportunity.detail(for: advice.section))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func forecastRow(_ title: String, _ horizon: String,
                             icon: String, tint: Color, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Label(title, systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(horizon)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: .rect(cornerRadius: 12))
        .help("Вероятностная оценка Claude по текущим данным и новостям. Это не гарантия и не индивидуальная инвестиционная рекомендация.")
    }

    private func points(_ title: String, _ items: [String], icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: icon)
                        .font(.caption)
                        .foregroundStyle(color)
                        .padding(.top, 1)
                    Text(item)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @MainActor
    private func request() {
        guard !running else { return }
        running = true
        error = nil
        Task {
            do {
                _ = try await model.generateAIAdvice(
                    row: row,
                    market: market,
                    sector: sector,
                    sectorName: sectorName,
                    news: news
                )
            } catch {
                self.error = error.localizedDescription
            }
            running = false
        }
    }
}
