import SwiftUI

/// «Почему движется»: разложение изменения на рынок / сектор / компанию и свежие новости.
struct ReasonBlock: View {
    let row: StockRow
    let market: Snapshot?
    let sector: Snapshot?
    let sectorName: String?
    let news: [NewsItem]
    var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Почему движется").font(.headline)
                if let sectorName {
                    Text(sectorName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }

            if let snap = row.snap {
                ForEach(reasons(snap), id: \.label) { r in
                    card(r)
                }
                if row.item.exchange == .kase {
                    Text("Цена в тенге, а рынок и сектор — в долларах: часть расхождения даёт курс.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if !news.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Новости").font(.subheadline.weight(.semibold))
                    ForEach(Array(news.prefix(6))) { n in
                        if let link = n.link {
                            Link(destination: link) { newsBody(n) }
                                .buttonStyle(.plain)
                                .help("Открыть в браузере")
                        } else {
                            newsBody(n)
                        }
                    }
                }
            } else if !loading {
                Text("Свежих новостей по бумаге не нашлось.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func reasons(_ snap: Snapshot) -> [MoveReason] {
        [ReasonEngine.breakdown(label: "день", bars: 1, stock: snap, market: market, sector: sector),
         ReasonEngine.breakdown(label: "месяц", bars: 22, stock: snap, market: market, sector: sector)]
            .compactMap { $0 }
    }

    private func card(_ r: MoveReason) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("За \(r.label)").font(.subheadline.weight(.semibold))
                Spacer()
                Text(Fmt.pct(r.total))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.trend(r.total))
            }
            part("весь рынок", r.market)
            if let s = r.sector {
                part(sectorName.map { "сектор · \($0)" } ?? "сектор", s)
            }
            part("сама компания", r.company)
            Text(r.verdict).font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
    }

    private func part(_ name: String, _ value: Double) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text("\(Fmt.pct(value, 1)) п.п.")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Palette.trend(value))
        }
    }

    private func newsBody(_ n: NewsItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n.title)
                .font(.callout)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text("\(n.date.formatted(date: .abbreviated, time: .omitted))\(n.publisher.isEmpty ? "" : " · \(n.publisher)")")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}
