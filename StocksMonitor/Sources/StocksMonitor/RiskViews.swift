import SwiftUI

/// Панель «Риск портфеля»: насколько сильно может качнуться весь портфель
/// и откуда этот риск берётся. Не прогноз направления.
struct PortfolioRiskPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let result = model.portfolioRisk()
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Риск портфеля").font(.headline)
                Spacer()
                Text("по истории за год").font(.caption).foregroundStyle(.secondary)
            }
            if let r = result.report {
                content(r, skipped: result.skipped)
            } else {
                Text(result.skipped.isEmpty
                     ? "Укажите количество акций у позиций — без него риск портфеля не посчитать."
                     : "Пока нет данных по позициям: \(result.skipped.joined(separator: ", ")). Дождитесь проверки.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22)   // отступы добавляет сам glassCard
    }

    @ViewBuilder
    private func content(_ r: RiskEngine.Report, skipped: [String]) -> some View {
        let cur = model.riskCurrency
        let total = model.fromUSD(r.totalUSD)

        let partial = r.covered < 0.9
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
            tile("Разброс портфеля",
                 r.volatility.map { "\(Fmt.num($0, 0))% в год" } ?? "—",
                 r.volatility.map { partial ? "по \(Fmt.num(r.covered * 100, 0))% портфеля" : VolatilityBand($0).title },
                 help: "Годовая волатильность портфеля с учётом того, как бумаги ходят друг относительно друга. Индекс S&P 500 — обычно 15–20%.")
            tile("Плохой месяц",
                 r.badMonth.map { "−\(Fmt.num($0, 0))%" } ?? "—",
                 r.badMonth.map { "≈ −\(Fmt.compactMoney(total * $0 / 100, cur)) · 1 раз из 20" },
                 color: Palette.down,
                 help: "Потеря за месяц, которая по статистике случается примерно раз в 20 месяцев. Не предел: в кризис бывает хуже.")
            tile("Плохой год",
                 r.badYear.map { "−\(Fmt.num($0, 0))%" } ?? "—",
                 r.badYear.map { "≈ −\(Fmt.compactMoney(total * $0 / 100, cur)) · 1 раз из 20" },
                 color: Palette.down,
                 help: "Потеря за год, которая по статистике случается примерно раз в 20 лет. Реальные обвалы бывают глубже — смотрите стресс-тест.")
            tile("Бета к S&P 500",
                 r.beta.map { Fmt.num($0, 2) } ?? "—",
                 r.beta.map { $0 > 1.15 ? "сильнее рынка" : ($0 < 0.85 ? "спокойнее рынка" : "как рынок") },
                 help: "Насколько портфель в среднем усиливает движения рынка: 1,5 — рынок −10%, портфель около −15%.")
        }

        if let v = r.volatility, let u = r.undiversified, u > v + 0.5 {
            Label("Если бы бумаги ходили строго вместе, разброс был бы \(Fmt.num(u, 0))%. Диверсификация снижает его до \(Fmt.num(v, 0))%.",
                  systemImage: "square.stack.3d.down.right")
                .font(.callout).foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 6) {
            Text("Стресс-тест: если рынок повторит обвал").font(.subheadline.weight(.semibold))
            ForEach(r.scenarios) { s in
                HStack {
                    Text(s.title)
                    Text("S&P −\(Fmt.num(s.marketDrop, 0))%").foregroundStyle(.secondary)
                    Spacer()
                    Text("−\(Fmt.num(s.portfolioDrop, 0))%").foregroundStyle(Palette.down).monospacedDigit()
                    Text("≈ −\(Fmt.compactMoney(total * s.portfolioDrop / 100, cur))")
                        .foregroundStyle(.secondary).monospacedDigit()
                        .frame(minWidth: 90, alignment: .trailing)
                }
                .font(.callout)
            }
            Text("Оценка через бету: учитывает только связь с рынком. Собственные провалы компаний (плохой отчёт, скандал) добавляются сверху. После всех трёх обвалов рынок восстанавливался — после 2008 года примерно за 5 лет.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        positionsTable(r)

        if r.sectors.count > 1 || r.sectors.first?.name != "Сектор не определён" {
            VStack(alignment: .leading, spacing: 4) {
                Text("По секторам").font(.subheadline.weight(.semibold))
                ForEach(r.sectors, id: \.name) { s in
                    HStack(spacing: 8) {
                        Text(s.name).frame(width: 190, alignment: .leading).lineLimit(1)
                        GeometryReader { g in
                            Capsule().fill(Palette.price.opacity(0.7))
                                .frame(width: max(2, g.size.width * s.share))
                        }
                        .frame(height: 8)
                        Text("\(Fmt.num(s.share * 100, 0))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                    .font(.callout)
                }
            }
        }

        let notes = r.warnings
            + (r.noHistory.isEmpty ? [] : ["Мало истории (меньше \(RiskEngine.minDays) торговых дней): \(r.noHistory.joined(separator: ", ")). Разброс и плохой месяц/год посчитаны без них, в стресс-тесте для них взята бета 1. У недавно вышедших на биржу компаний риск обычно выше среднего."])
            + (skipped.isEmpty ? [] : ["Не учтены (нет цены или курса): \(skipped.joined(separator: ", "))."])
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(notes, id: \.self) { n in
                    Label(n, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(Kind.risk.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func positionsTable(_ r: RiskEngine.Report) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
            GridRow {
                Text("Бумага")
                Text("Доля денег").gridColumnAlignment(.trailing)
                Text("Доля риска").gridColumnAlignment(.trailing)
                Text("Разброс").gridColumnAlignment(.trailing)
                Text("Бета").gridColumnAlignment(.trailing)
            }
            .font(.caption).foregroundStyle(.secondary)
            ForEach(r.positions) { p in
                GridRow {
                    Text(p.ticker).font(.callout.weight(.semibold)).monospaced()
                    Text("\(Fmt.num(p.weight * 100, 0))%")
                    Text(p.riskShare.map { "\(Fmt.num($0 * 100, 0))%" } ?? "—")
                        .foregroundStyle((p.riskShare ?? 0) > p.weight * 1.5 && (p.riskShare ?? 0) > 0.25
                                         ? Kind.risk.color : .primary)
                    Text(p.volatility.map { "\(Fmt.num($0, 0))%" } ?? "—")
                    Text(p.beta.map { Fmt.num($0, 2) } ?? "—")
                }
                .font(.callout).monospacedDigit()
            }
        }
        .help("Доля риска — какая часть разброса портфеля приходится на бумагу. Если она заметно больше доли денег, бумага «шумит» сильнее остальных.")
    }

    private func tile(_ title: String, _ value: String, _ sub: String?, color: Color = .primary, help: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            if let sub { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 14))
        .help(help)
    }
}
