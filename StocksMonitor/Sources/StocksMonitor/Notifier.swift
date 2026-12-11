import AppKit
import SwiftUI
import UserNotifications

/// Нативные уведомления macOS. Клик по уведомлению открывает окно приложения.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private let maxIndividual = 4

    /// Без app-бандла (запуск из Xcode) у процесса нет bundleProxy, и
    /// `UNUserNotificationCenter.current()` падает с "bundleProxyForCurrentProcess is nil".
    /// В таком режиме уведомления просто выключаем — остальное приложение работает.
    var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }
    private var hasBundle: Bool { isAvailable }

    func setup() {
        guard hasBundle else {
            NSLog("StocksMonitor: запуск без app-бандла — уведомления отключены (используйте build.sh --install)")
            return
        }
        UNUserNotificationCenter.current().delegate = self
    }

    /// Запрашивает разрешение (если ещё не спрашивали) и возвращает, можно ли показывать уведомления.
    func ensureAuthorized() async -> Bool {
        guard hasBundle else { return false }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                NSLog("StocksMonitor: requestAuthorization failed: \(error)")
                return false
            }
        default:
            return false
        }
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!
        NSWorkspace.shared.open(url)
    }

    func sendTest() async -> Bool {
        guard await ensureAuthorized() else { return false }
        send(title: "📈 Stocks Monitor", subtitle: "Тестовое уведомление",
             body: "Уведомления работают. Нажмите, чтобы открыть приложение.", sound: true, thread: "test")
        return true
    }

    /// Возвращает false, если уведомления запрещены.
    @discardableResult
    func notify(_ signals: [Signal]) async -> Bool {
        guard !signals.isEmpty else { return true }
        guard await ensureAuthorized() else { return false }
        let sorted = signals.sorted { $0.kind.order < $1.kind.order }
        for (i, s) in sorted.prefix(maxIndividual).enumerated() {
            send(title: "\(s.kind.emoji) \(s.name) (\(s.ticker))", subtitle: s.title, body: s.text,
                 sound: i == 0, thread: s.section.rawValue)
        }
        let rest = sorted.dropFirst(maxIndividual)
        if !rest.isEmpty {
            let names = Set(rest.map(\.ticker)).sorted().joined(separator: ", ")
            send(title: "📈 Stocks Monitor", subtitle: "Ещё \(rest.count) сигнал(ов)",
                 body: "\(names). Нажмите, чтобы открыть подробности.", sound: false, thread: "summary")
        }
        return true
    }

    func send(title: String, subtitle: String, body: String, sound: Bool, thread: String) {
        guard hasBundle else {
            NSLog("StocksMonitor (без бандла): %@ — %@", title, subtitle)
            return
        }
        let c = UNMutableNotificationContent()
        c.title = title
        c.subtitle = subtitle
        c.body = body
        c.threadIdentifier = thread
        if sound { c.sound = .default }
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) { error in
            if let error { NSLog("StocksMonitor: notification failed: \(error)") }
        }
    }

    // Показывать уведомления, даже когда окно приложения открыто
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async {
            MainWindow.shared.show(tab: .signals)
        }
        completionHandler()
    }
}

/// Главное окно (AppKit-обёртка). Пока оно открыто, приложение видно в Dock и в ⌘-Tab.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()
    private(set) var window: NSWindow?

    func show(tab: Tab? = nil) {
        if let tab { AppModel.shared.selectedTab = tab }
        if window == nil {
            let host = NSHostingController(rootView: MainView().environment(AppModel.shared))
            host.sceneBridgingOptions = [.toolbars, .title]
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.title = "Stocks Monitor"
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.setContentSize(NSSize(width: 1200, height: 760))
            w.setFrameAutosaveName("StocksMonitorMain")
            if !w.setFrameUsingName("StocksMonitorMain") { w.center() }
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppModel.shared.startLivePolling()
    }

    func windowWillClose(_ notification: Notification) {
        AppModel.shared.stopLivePolling()
        NSApp.setActivationPolicy(.accessory)
    }
}
