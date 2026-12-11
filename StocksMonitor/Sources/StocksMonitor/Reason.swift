import Foundation

/// Отраслевой ETF, по которому видно, как двигался сектор целиком.
enum SectorETF {
    static func etf(for sector: String?) -> String? {
        switch sector {
        case "Technology": return "XLK"
        case "Communication Services": return "XLC"
        case "Consumer Cyclical": return "XLY"
        case "Consumer Defensive": return "XLP"
        case "Financial Services": return "XLF"
        case "Healthcare": return "XLV"
        case "Industrials": return "XLI"
        case "Basic Materials": return "XLB"
        case "Energy": return "XLE"
        case "Utilities": return "XLU"
        case "Real Estate": return "XLRE"
        default: return nil
        }
    }

    static func title(for sector: String?) -> String {
        guard let sector else { return "сектор" }
        return sector
    }
}

/// Разложение движения бумаги на три части: рынок, сектор и сама компания.
///
/// Считается просто и без модели: сколько дал рынок, сколько добавил/отнял сектор
/// сверх рынка и что осталось на саму компанию. Сумма частей всегда равна общему
/// изменению, поэтому цифры не «врут» — их можно проверить глазами.
struct MoveReason {
    let label: String          // «за месяц»
    let total: Double          // изменение бумаги, %
    let market: Double         // вклад рынка, п.п.
    let sector: Double?        // вклад сектора сверх рынка, п.п.
    let company: Double        // всё остальное, п.п.

    /// Кто дал наибольший вклад — короткий вывод.
    var verdict: String {
        guard abs(total) >= 2 else { return "Движение небольшое — объяснять нечего." }
        let parts: [(name: String, value: Double)] = [
            ("рынок", market),
            ("сектор", sector ?? 0),
            ("компания", company),
        ]
        guard let biggest = parts.max(by: { abs($0.value) < abs($1.value) }) else { return "" }
        // если вклад компании и рынка сопоставим — честнее сказать «и то и то»
        if biggest.name == "компания", abs(company) < abs(market) * 1.2 {
            return "И общий рынок, и сама компания."
        }
        switch biggest.name {
        case "рынок": return "Двигается вместе со всем рынком."
        case "сектор": return "Двигается вместе со своим сектором."
        default: return "Похоже, дело в самой компании — смотрите новости и отчётность."
        }
    }
}

enum ReasonEngine {
    /// - Parameters:
    ///   - bars: окно в торговых днях (1 = день, 22 ≈ месяц).
    static func breakdown(label: String,
                          bars: Int,
                          stock: Snapshot,
                          market: Snapshot?,
                          sector: Snapshot?) -> MoveReason? {
        guard let total = stock.change(bars) else { return nil }
        let marketPart = market?.change(bars) ?? 0
        let sectorPart = sector?.change(bars).map { $0 - marketPart }
        let company = total - (sector?.change(bars) ?? marketPart)
        return MoveReason(label: label,
                          total: total,
                          market: marketPart,
                          sector: sectorPart,
                          company: company)
    }
}
