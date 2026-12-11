import AppKit
import SwiftUI

// MARK: - Цвета

extension Color {
    /// Цвет с отдельными значениями для светлой и тёмной темы.
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let v = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255,
                           green: CGFloat((v >> 8) & 0xff) / 255,
                           blue: CGFloat(v & 0xff) / 255, alpha: 1)
        })
    }
}

/// Категориальная палитра для графиков (проверена валидатором: CVD/контраст, светлая и тёмная темы).
enum Palette {
    static let price = Color.dynamic(light: 0x257de0, dark: 0x338ced)   // синий
    static let sma50 = Color.dynamic(light: 0xf47230, dark: 0xe76624)   // оранжевый
    static let sma200 = Color.dynamic(light: 0x00b894, dark: 0x00a888)  // бирюзовый

    static let up = Color.green
    static let down = Color.red

    static func trend(_ v: Double?) -> Color {
        guard let v else { return .secondary }
        return v >= 0 ? up : down
    }

    /// Цвет RSI: перегрев — красный, перепроданность — зелёный, рабочий диапазон — обычный.
    static func rsi(_ v: Double?, overbought: Double = 70, oversold: Double = 30) -> Color {
        guard let v else { return .secondary }
        if v >= overbought { return down }
        if v <= oversold { return up }
        return .primary
    }
}

// MARK: - Фон

/// Мягкий цветной mesh-градиент. Стеклу нужно, что преломлять.
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.55, 0], [1, 0],
                [0, 0.5], [0.45, 0.55], [1, 0.45],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: dark
                ? [Color(red: 0.05, green: 0.10, blue: 0.16), Color(red: 0.04, green: 0.20, blue: 0.22), Color(red: 0.10, green: 0.08, blue: 0.22),
                   Color(red: 0.03, green: 0.16, blue: 0.14), Color(red: 0.06, green: 0.10, blue: 0.18), Color(red: 0.14, green: 0.08, blue: 0.20),
                   Color(red: 0.03, green: 0.07, blue: 0.10), Color(red: 0.05, green: 0.14, blue: 0.16), Color(red: 0.07, green: 0.06, blue: 0.14)]
                : [Color(red: 0.86, green: 0.95, blue: 0.97), Color(red: 0.84, green: 0.96, blue: 0.90), Color(red: 0.91, green: 0.89, blue: 0.99),
                   Color(red: 0.88, green: 0.97, blue: 0.93), Color(red: 0.95, green: 0.97, blue: 0.99), Color(red: 0.95, green: 0.90, blue: 0.98),
                   Color(red: 0.90, green: 0.94, blue: 0.99), Color(red: 0.87, green: 0.96, blue: 0.96), Color(red: 0.97, green: 0.93, blue: 0.95)]
        )
        .ignoresSafeArea()
    }
}

// MARK: - Стеклянные элементы

extension View {
    /// Стеклянная карточка Liquid Glass.
    func glassCard(cornerRadius: CGFloat = 20, tint: Color? = nil, interactive: Bool = false) -> some View {
        padding(16)
            .glassEffect(.regular.tint(tint).interactive(interactive), in: .rect(cornerRadius: cornerRadius))
    }
}

/// Капсула с изменением цены: стрелка + число, тон стекла по знаку.
struct ChangePill: View {
    let value: Double?
    var digits = 1
    var font: Font = .callout

    var body: some View {
        HStack(spacing: 3) {
            if let value {
                Image(systemName: value >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Palette.trend(value))
            }
            Text(Fmt.pct(value, digits)).monospacedDigit()
        }
        .font(font.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background((value.map { Palette.trend($0) } ?? Color.secondary).opacity(0.16), in: .capsule)
    }
}

/// Насколько широко сейчас можно показать таблицу: на узком окне прячем второстепенные колонки.
enum TableDensity {
    case narrow, medium, wide

    init(width: CGFloat) {
        if width >= 880 { self = .wide }
        else if width >= 680 { self = .medium }
        else { self = .narrow }
    }

    var showsEntry: Bool { self == .wide }
    var showsTarget: Bool { self == .wide }
    var showsDrawdown: Bool { self != .narrow }
    var showsPosition: Bool { self != .narrow }
    var showsShare: Bool { self != .narrow }
}

/// Значение RSI с явной подсветкой зоны: перекупленность — красным, перепроданность — зелёным.
struct RSIValue: View {
    let value: Double?
    var overbought: Double = 70
    var oversold: Double = 30
    var font: Font = .callout.weight(.semibold)

    private var hot: Bool { value.map { $0 >= overbought } ?? false }
    private var cold: Bool { value.map { $0 <= oversold } ?? false }

    var body: some View {
        let color = Palette.rsi(value, overbought: overbought, oversold: oversold)
        HStack(spacing: 4) {
            Text(Fmt.num(value, 0))
                .font(font)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(color)
                .padding(.horizontal, hot || cold ? 6 : 0)
                .padding(.vertical, hot || cold ? 1 : 0)
                .background(hot || cold ? color.opacity(0.18) : Color.clear, in: .capsule)
            if hot {
                Image(systemName: "flame.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(color)
                    .help("Перекупленность: RSI выше \(Int(overbought))")
            } else if cold {
                Image(systemName: "snowflake")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(color)
                    .help("Перепроданность: RSI ниже \(Int(oversold))")
            }
        }
    }
}

/// Единый переключатель периода D / W / M / Y / ∞ — одинаковый в списке «К покупке» и на графике.
struct PeriodSwitch: View {
    @Binding var period: TrendPeriod
    var help: String = "D — день, W — неделя, M — месяц, Y — год, ∞ — всё время"

    var body: some View {
        Picker("Период", selection: $period) {
            ForEach(TrendPeriod.allCases) { Text($0.short).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 160)
        .help(help)
    }
}

/// Маленькая метрика: подпись сверху, значение снизу.
struct Metric: View {
    let title: String
    let value: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Цветная точка вида сигнала (всегда рядом с текстом, цвет не единственный носитель смысла).
struct KindDot: View {
    let kind: Kind
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(kind.color).frame(width: size, height: size)
            .shadow(color: kind.color.opacity(0.6), radius: 3)
    }
}

extension Kind {
    var symbol: String {
        switch self {
        case .warn: "exclamationmark.triangle.fill"
        case .risk: "flame.fill"
        case .buy: "cart.fill.badge.plus"
        case .info: "info.circle.fill"
        }
    }
}
