import CoreGraphics
import ImageIO
import SwiftUI

/// Кэш логотипов компаний.
///
/// Держим его актором: раньше словари были статическими и писались из задач разных
/// карточек — гонка портила память и приложение падало в SwiftUI. Картинки храним
/// как `CGImage` (готовы к отрисовке, без ленивого декодирования в момент показа).
actor LogoCache {
    static let shared = LogoCache()

    private var memory: [String: CGImage] = [:]
    private var missing: Set<String> = []

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 12
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"]
        return URLSession(configuration: c)
    }()

    func image(for item: StockItem) async -> CGImage? {
        if let cached = memory[item.ticker] { return cached }
        if missing.contains(item.ticker) { return nil }
        for symbol in Self.candidates(item) {
            if let image = await download(symbol) {
                memory[item.ticker] = image
                return image
            }
        }
        missing.insert(item.ticker)
        return nil
    }

    /// У казахстанских бумаг логотип чаще есть у GDR/ADR на Yahoo — его и пробуем первым.
    private static func candidates(_ item: StockItem) -> [String] {
        var out: [String] = []
        if item.exchange == .kase, let proxy = KaseClient.yahooProxy[item.ticker] {
            out.append(proxy)
        }
        if !out.contains(item.ticker) { out.append(item.ticker) }
        return out
    }

    private func download(_ symbol: String) async -> CGImage? {
        let encoded = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol
        guard let url = URL(string: "https://financialmodelingprep.com/image-stock/\(encoded).png"),
              let (data, response) = try? await session.data(from: url) else { return nil }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { return nil }
        // Для неизвестного тикера сервис отдаёт текстовую заглушку — она просто не декодируется.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width > 4, image.height > 4 else { return nil }
        return image
    }
}

/// Квадратный логотип бумаги. Если картинки нет — цветной квадрат с первой буквой.
struct TickerLogo: View {
    let item: StockItem
    var size: CGFloat = 22

    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.26))
        .task(id: item.ticker) {
            image = await LogoCache.shared.image(for: item)
        }
    }

    private var fallback: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(fallbackGradient)
            Text(initial)
                .font(.system(size: size * 0.48, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private var initial: String {
        let base = item.ticker.split(separator: ".").first.map(String.init) ?? item.ticker
        return String(base.prefix(1)).uppercased()
    }

    private var fallbackGradient: LinearGradient {
        let colors: [Color] = [.teal, .blue, .indigo, .purple, .orange, .green, .pink, .brown]
        let hash = abs(item.ticker.hashValue)
        let a = colors[hash % colors.count]
        let b = colors[(hash / 7 + 3) % colors.count]
        return LinearGradient(colors: [a, b], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
