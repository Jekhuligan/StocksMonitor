import AppKit
import Observation
import SwiftUI

@main
enum StocksMonitorMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// Строка меню: левый клик сразу открывает окно, правый — меню «Открыть / Закрыть».
/// Отдельной панели с рынками больше нет.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        Notifier.shared.setup()
        AppModel.shared.start()
        updateStatusItem()
        observeModel()
    }

    /// Без SwiftUI-сцены главное меню нужно собрать вручную: иначе не работают ⌘Q и ⌘C/⌘V.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem(title: "Stocks Monitor", action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        appMenu.addItem(withTitle: "О Stocks Monitor",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: "Закрыть", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)

        let editItem = NSMenuItem(title: "Правка", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Правка")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        editMenu.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Повторить", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Выделить всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.action = #selector(statusItemClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let open = NSMenuItem(title: "Открыть приложение", action: #selector(openApp), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Закрыть", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        updateStatusItem()
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let active = AppModel.shared.active
        let warn = active.contains { $0.kind == .warn }
        let symbol = warn ? "chart.line.downtrend.xyaxis" : "chart.line.uptrend.xyaxis"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Stocks Monitor")
            ?? NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Stocks Monitor")
            ?? NSImage(named: NSImage.applicationIconName)
        button.image = image
        button.image?.isTemplate = true
        button.title = active.isEmpty ? "" : " \(active.count)"
        button.toolTip = active.isEmpty ? "Stocks Monitor" : "Stocks Monitor: сигналов \(active.count)"
    }

    private func observeModel() {
        withObservationTracking {
            _ = AppModel.shared.active
            _ = AppModel.shared.lastError
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateStatusItem()
                self?.observeModel()
            }
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            MainWindow.shared.show()
        }
    }

    @objc private func openApp() {
        MainWindow.shared.show()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

struct CompactSignal: View {
    let signal: Signal
    var isNew = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: signal.kind.symbol)
                .font(.callout)
                .foregroundStyle(signal.kind.color)
                .frame(width: 28, height: 28)
                .background(signal.kind.color.opacity(0.18), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(signal.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(signal.ticker).font(.caption).foregroundStyle(.secondary)
                    if isNew { NewBadge() }
                    Spacer(minLength: 0)
                }
                Text(signal.title).font(.callout)
                Text(signal.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect(cornerRadius: 16))
        .glassEffect(.regular.tint(signal.kind.color.opacity(0.10)).interactive(), in: .rect(cornerRadius: 16))
    }
}

struct NewBadge: View {
    var body: some View {
        Text("NEW")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.red, in: .capsule)
    }
}

struct NotificationsWarning: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bell.slash.fill").foregroundStyle(.orange)
            Text("Уведомления выключены в macOS").font(.callout)
            Spacer()
            Button("Включить…") { Notifier.openSystemSettings() }
                .buttonStyle(.glass)
        }
        .padding(10)
        .glassEffect(.regular.tint(.orange.opacity(0.2)), in: .rect(cornerRadius: 14))
    }
}
