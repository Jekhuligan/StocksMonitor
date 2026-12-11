import Foundation

/// Отметка сборки для проверки, что запущена именно свежая версия.
enum BuildInfo {
    static var stamp: String {
        let url = Bundle.main.executableURL ?? Bundle.main.bundleURL
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? Date()
        return date.formatted(date: .numeric, time: .shortened)
    }
}
