import Foundation

/// Риск портфеля целиком: не прогноз направления, а размер возможных колебаний.
///
/// Всё считается по дневным доходностям за последний год:
/// - волатильность портфеля — с учётом того, как бумаги ходят друг относительно друга
///   (σ²ₚ = Σᵢⱼ wᵢ wⱼ covᵢⱼ), поэтому она меньше средней волатильности бумаг;
/// - вклад бумаги в риск — какая доля разброса портфеля приходится на неё
///   (wᵢ·(Σw)ᵢ / σ²ₚ; сумма вкладов = 100%);
/// - бета — насколько бумага в среднем усиливает движения рынка (cov(r, rₘ) / var(rₘ));
/// - стресс-тест — потеря портфеля, если рынок повторит известный обвал, через бету.
enum RiskEngine {
    /// Бумага для расчёта. Стоимость — в долларах, чтобы складывать тенге с долларами.
    struct Input {
        let ticker: String
        let valueUSD: Double
        let dates: [Date]
        let closes: [Double]
        let sector: String?
        let isFund: Bool
    }

    struct Position: Identifiable {
        let ticker: String
        let weight: Double            // доля денег, 0…1
        let volatility: Double?       // годовая, %
        let beta: Double?
        let riskShare: Double?        // доля риска портфеля, 0…1
        let isFund: Bool
        var id: String { ticker }
    }

    struct Scenario: Identifiable {
        let title: String
        let marketDrop: Double        // %, положительное число
        let portfolioDrop: Double     // %, положительное число
        var id: String { title }
    }

    struct Pair: Identifiable {
        let a: String, b: String
        let correlation: Double
        var id: String { a + "|" + b }
    }

    struct Report {
        let totalUSD: Double
        let positions: [Position]
        /// Доля стоимости, по которой хватило истории для волатильности.
        let covered: Double
        /// Бумаги без истории: в волатильности не учтены, в стресс-тесте взята бета 1.
        let noHistory: [String]
        let volatility: Double?
        /// Какой была бы волатильность, если бы бумаги ходили строго вместе (Σ wᵢσᵢ).
        let undiversified: Double?
        let beta: Double?
        /// Потеря, которая случается примерно 1 раз из 20: за месяц и за год, %.
        let badMonth: Double?
        let badYear: Double?
        let scenarios: [Scenario]
        let sectors: [(name: String, share: Double)]
        let twins: [Pair]
        /// Эффективное число позиций: 1 / Σw². Десять равных долей = 10, одна большая = ~1.
        let effectiveCount: Double
        let warnings: [String]
    }

    /// Обвалы S&P 500 от пика до дна.
    static let crashes: [(title: String, drop: Double)] = [
        ("2008–2009, финансовый кризис", 56.8),
        ("2020, COVID (за месяц)", 33.9),
        ("2022, рост ставок", 25.4),
    ]

    /// z-оценка для «1 раза из 20» (5% худших исходов нормального распределения).
    static let z95 = 1.645
    /// Минимум общих дней для оценки ковариаций.
    static let minDays = 60
    /// Пороговые значения для предупреждений.
    static let heavyWeight = 0.20
    static let heavySector = 0.40
    static let twinCorrelation = 0.70

    // MARK: - Ряды доходностей

    private static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    /// Дневные лог-доходности по датам. Даты нужны, чтобы сопоставлять бумаги
    /// с разных бирж: у Лондона и Нью-Йорка разные праздники.
    static func returns(dates: [Date], closes: [Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        let n = min(dates.count, closes.count)
        guard n > 1 else { return out }
        for i in 1..<n where closes[i - 1] > 0 && closes[i] > 0 {
            out[dayKey.string(from: dates[i])] = log(closes[i] / closes[i - 1])
        }
        return out
    }

    /// Выборочная ковариация двух рядов по общим дням. nil — общих дней мало.
    static func covariance(_ a: [String: Double], _ b: [String: Double], days: Set<String>? = nil) -> Double? {
        let common = days ?? Set(a.keys).intersection(b.keys)
        guard common.count >= minDays else { return nil }
        var xs: [Double] = [], ys: [Double] = []
        xs.reserveCapacity(common.count); ys.reserveCapacity(common.count)
        for d in common { if let x = a[d], let y = b[d] { xs.append(x); ys.append(y) } }
        guard xs.count >= minDays else { return nil }
        let mx = xs.reduce(0, +) / Double(xs.count)
        let my = ys.reduce(0, +) / Double(ys.count)
        var s = 0.0
        for i in xs.indices { s += (xs[i] - mx) * (ys[i] - my) }
        return s / Double(xs.count - 1)
    }

    static func beta(_ r: [String: Double], market: [String: Double]) -> Double? {
        guard let cov = covariance(r, market), let v = covariance(market, market), v > 0 else { return nil }
        return cov / v
    }

    /// Потеря «1 раз из 20» за `days` торговых дней при годовой волатильности `vol` (%).
    /// Лог-нормальная модель без учёта среднего роста; реальные хвосты толще.
    static func badCase(vol: Double, days: Double) -> Double {
        let sigma = vol / 100 * (days / 252).squareRoot()
        return (1 - exp(-z95 * sigma)) * 100
    }

    // MARK: - Отчёт по портфелю

    static func analyze(_ inputs: [Input], market: (dates: [Date], closes: [Double])?) -> Report? {
        let items = inputs.filter { $0.valueUSD > 0 }
        let total = items.reduce(0) { $0 + $1.valueUSD }
        guard total > 0 else { return nil }

        let marketR = market.map { returns(dates: $0.dates, closes: $0.closes) }
        let series = items.map { returns(dates: $0.dates, closes: $0.closes) }

        // Бумаги, по которым хватает истории, и общие для них дни.
        let usable = items.indices.filter { series[$0].count >= minDays }
        var common = usable.first.map { Set(series[$0].keys) } ?? []
        for i in usable.dropFirst() { common.formIntersection(series[i].keys) }
        let covOK = !usable.isEmpty && common.count >= minDays

        let coveredValue = usable.reduce(0) { $0 + items[$1].valueUSD }
        var vols: [Int: Double] = [:]
        var betas: [Int: Double] = [:]
        for i in items.indices {
            if let v = TA.volatility(items[i].closes) { vols[i] = v }
            if let m = marketR, let b = beta(series[i], market: m) { betas[i] = b }
        }

        // Ковариационная матрица по общим дням и риск портфеля.
        var volatility: Double?
        var undiversified: Double?
        var riskShares: [Int: Double] = [:]
        var cov: [[Double]] = []
        if covOK, coveredValue > 0 {
            let w = usable.map { items[$0].valueUSD / coveredValue }
            cov = usable.map { i in usable.map { j in covariance(series[i], series[j], days: common) ?? 0 } }
            let sigmaW = cov.map { row in zip(row, w).reduce(0) { $0 + $1.0 * $1.1 } }
            let variance = zip(w, sigmaW).reduce(0) { $0 + $1.0 * $1.1 }
            if variance > 0 {
                volatility = (variance * 252).squareRoot() * 100
                for (k, i) in usable.enumerated() { riskShares[i] = w[k] * sigmaW[k] / variance }
                undiversified = w.indices.reduce(0) { $0 + w[$1] * (cov[$1][$1] * 252).squareRoot() * 100 }
            }
        }

        // Бета портфеля: у бумаг без оценки считаем бету равной 1 (как у рынка).
        let betaKnown = items.indices.contains { betas[$0] != nil }
        let beta: Double? = betaKnown
            ? items.indices.reduce(0) { $0 + items[$1].valueUSD / total * (betas[$1] ?? 1) }
            : nil

        let scenarios: [Scenario] = crashes.map { c in
            let loss = items.indices.reduce(0.0) { acc, i in
                let b = betas[i] ?? 1
                return acc + items[i].valueUSD / total * min(95, max(0, b * c.drop))
            }
            return Scenario(title: c.title, marketDrop: c.drop, portfolioDrop: loss)
        }

        let positions = items.indices.map { i in
            Position(ticker: items[i].ticker,
                     weight: items[i].valueUSD / total,
                     volatility: vols[i],
                     beta: betas[i],
                     riskShare: riskShares[i],
                     isFund: items[i].isFund)
        }.sorted { $0.weight > $1.weight }

        // Сектора: фонды отдельно — у широкого фонда нет одного сектора.
        var bySector: [String: Double] = [:]
        for it in items {
            let name = it.isFund ? "Фонды (ETF)" : (it.sector ?? "Сектор не определён")
            bySector[name, default: 0] += it.valueUSD / total
        }
        let sectors = bySector.map { (name: $0.key, share: $0.value) }.sorted { $0.share > $1.share }

        // Пары, которые ходят почти одинаково.
        var twins: [Pair] = []
        if covOK {
            for a in usable.indices {
                for b in usable.indices where b > a {
                    let i = usable[a], j = usable[b]
                    guard !items[i].isFund, !items[j].isFund, cov[a][a] > 0, cov[b][b] > 0 else { continue }
                    let rho = cov[a][b] / (cov[a][a] * cov[b][b]).squareRoot()
                    if rho >= twinCorrelation {
                        twins.append(Pair(a: items[i].ticker, b: items[j].ticker, correlation: rho))
                    }
                }
            }
        }

        let effective = 1 / items.reduce(0) { $0 + pow($1.valueUSD / total, 2) }

        var warnings: [String] = []
        for p in positions where !p.isFund && p.weight > heavyWeight {
            warnings.append("\(p.ticker) — \(Fmt.num(p.weight * 100, 0))% портфеля. Для отдельной компании обычно держат не больше 5–10%: если с ней что-то случится, пострадает весь портфель.")
        }
        for p in positions {
            if let rs = p.riskShare, rs > 0.25, rs > p.weight * 1.5 {
                warnings.append("\(p.ticker) занимает \(Fmt.num(p.weight * 100, 0))% денег, но даёт \(Fmt.num(rs * 100, 0))% всего риска портфеля — она самая «шумная».")
            }
        }
        for s in sectors where s.name != "Фонды (ETF)" && s.name != "Сектор не определён" && s.share > heavySector {
            warnings.append("Сектор «\(s.name)» — \(Fmt.num(s.share * 100, 0))% портфеля. Плохие новости для отрасли ударят сразу по нескольким бумагам.")
        }
        for t in twins {
            warnings.append("\(t.a) и \(t.b) ходят почти одинаково (корреляция \(Fmt.num(t.correlation, 2))): по риску это почти одна позиция.")
        }
        if items.count >= 2 && effective < 3 {
            warnings.append("По сути в портфеле около \(Fmt.num(effective, 1)) независимых позиций. Ощутимо снижают риск примерно 10–15 бумаг из разных секторов или широкий индексный фонд.")
        }

        let noHistory = items.indices.filter { !usable.contains($0) }.map { items[$0].ticker }
        return Report(
            totalUSD: total,
            positions: positions,
            covered: coveredValue / total,
            noHistory: noHistory,
            volatility: volatility,
            undiversified: undiversified,
            beta: beta,
            badMonth: volatility.map { badCase(vol: $0, days: 21) },
            badYear: volatility.map { badCase(vol: $0, days: 252) },
            scenarios: scenarios,
            sectors: sectors,
            twins: twins,
            effectiveCount: effective,
            warnings: warnings
        )
    }
}
