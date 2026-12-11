import ServiceManagement
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Tab.allCases, selection: $model.selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .badge(badge(for: tab))
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            ZStack {
                AppBackground().backgroundExtensionEffect()
                Group {
                    switch model.selectedTab ?? .signals {
                    case .signals: SignalsView()
                    case .portfolio: StockGridView(section: .portfolio)
                    case .watchlist: StockGridView(section: .watchlist)
                    case .market: MarketView()
                    case .history: HistoryView()
                    case .help: ReferenceView()
                    case .settings: SettingsView()
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .status) {
                HStack(spacing: 6) {
                    Text(model.lastError ?? model.statusText)
                        .font(.caption)
                        .foregroundStyle(model.lastError == nil ? Color.secondary : Color.red)
                    Text("· сборка \(BuildInfo.stamp)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
            }
            ToolbarItem {
                Button { Task { await model.check() } } label: {
                    Label("Проверить сейчас", systemImage: "arrow.clockwise")
                }
                .disabled(model.isChecking)
                .help("Проверить рынок сейчас")
            }
        }
        .frame(minWidth: 960, minHeight: 600)
    }

    private func badge(for tab: Tab) -> Int {
        switch tab {
        case .signals: model.active.count
        case .portfolio: model.signals(for: .portfolio).count
        case .watchlist: model.signals(for: .watchlist).count
        case .market: model.signals(for: .market).count
        default: 0
        }
    }
}

/// Заголовок экрана: крупный, в духе macOS 26.
/// На узком окне элементы управления уходят под заголовок, чтобы ничего не наезжало.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    @State private var width: CGFloat = 0

    var body: some View {
        Group {
            if width > 0 && width < 1020 && !(trailing is EmptyView) {
                VStack(alignment: .leading, spacing: 12) {
                    titleBlock
                    trailing
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .lastTextBaseline) {
                    titleBlock
                    Spacer()
                    trailing
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let subtitle {
                Text(subtitle).foregroundStyle(.secondary)
            }
        }
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - Сигналы

struct SignalsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 22) {
                    ScreenHeader(title: "Сигналы", subtitle: model.statusText)

                    if model.notificationsDenied { NotificationsWarning() }

                    // Счётчики по видам
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                        ForEach(Kind.allCases, id: \.self) { kind in
                            let n = model.active.filter { $0.kind == kind }.count
                            HStack(spacing: 12) {
                                Image(systemName: kind.symbol)
                                    .font(.title3)
                                    .foregroundStyle(kind.color)
                                    .frame(width: 40, height: 40)
                                    .background(kind.color.opacity(0.18), in: .circle)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text("\(n)").font(.system(size: 26, weight: .bold, design: .rounded))
                                    Text(kind.title).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .glassCard(cornerRadius: 20, tint: n > 0 ? kind.color.opacity(0.10) : nil)
                        }
                    }

                    if model.active.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "checkmark.seal.fill").font(.system(size: 44)).foregroundStyle(.green)
                            Text(model.lastCheck == nil ? "Загружаю данные…" : "Всё спокойно").font(.title2.bold())
                            Text("Значимых событий по вашим бумагам и рынку нет.").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                        .glassCard(cornerRadius: 24)
                    }

                    ForEach(Kind.allCases, id: \.self) { kind in
                        let list = model.active.filter { $0.kind == kind }
                        if !list.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(kind.title).font(.title3.bold())
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12)], spacing: 12) {
                                    ForEach(list) { s in
                                        SignalCard(signal: s, isNew: model.newKeys.contains(s.key))
                                    }
                                }
                            }
                        }
                    }

                    if !model.errors.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Проблемы с данными", systemImage: "exclamationmark.icloud").font(.headline)
                            ForEach(model.errors, id: \.self) { Text("• \($0)").font(.callout).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassCard()
                    }

                    Legend()
                }
                .padding(28)
            }
        }
    }
}

struct SignalCard: View {
    let signal: Signal
    var isNew = false
    var date: Date? = nil
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: signal.kind.symbol)
                .font(.title3)
                .foregroundStyle(signal.kind.color)
                .frame(width: 38, height: 38)
                .background(signal.kind.color.opacity(0.18), in: .circle)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(signal.name).font(.headline).lineLimit(1)
                    Text("\(signal.ticker) · \(signal.section.title)").font(.caption).foregroundStyle(.secondary)
                    if isNew { NewBadge() }
                    Spacer(minLength: 0)
                    if let date {
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(signal.title).font(.body.weight(.medium))
                Text(signal.text).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 20, tint: signal.kind.color.opacity(0.08), interactive: signal.section != .market)
        .contentShape(.rect(cornerRadius: 20))
        .onTapGesture {
            guard signal.section != .market else { return }
            model.selectedTab = signal.section == .portfolio ? .portfolio : .watchlist
            model.focusTicker = signal.ticker
        }
    }
}

struct Legend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Как читать").font(.headline)
            ForEach(Kind.allCases, id: \.self) { k in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: k.symbol).foregroundStyle(k.color).frame(width: 18)
                    Text(.init(legendText(k)))
                }
            }
            Text("**RSI**: индекс силы (0–100), выше 70 перекуплена, ниже 30 перепродана. **SMA200**: средняя цена за 200 дней, граница долгосрочного тренда. **От макс.**: просадка от 52-недельного максимума.")
                .padding(.top, 4)
            Text("Сигналы технические и не являются инвестиционной рекомендацией. Перед решением проверяйте новости и отчётность компании.")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 20)
    }

    private func legendText(_ k: Kind) -> String {
        switch k {
        case .warn: "**Тревога**: резкое падение, слом тренда, большая просадка. Разберитесь в причине."
        case .risk: "**Риск отката**: бумага перегрета (высокий RSI, цена сильно выше SMA200). Можно частично зафиксировать прибыль."
        case .buy: "**Возможность**: перепроданность, скидка от максимума, целевая цена, коррекция рынка. Повод докупить."
        case .info: "**К сведению**: сильный рост, аномальный объём, достигнутый уровень прибыли."
        }
    }
}

// MARK: - Действия с бумагой (с подтверждением)

enum StockAction: Identifiable {
    case delete(StockItem)
    case move(StockItem)

    var id: String {
        switch self {
        case .delete(let i): "delete-\(i.ticker)"
        case .move(let i): "move-\(i.ticker)"
        }
    }
    var item: StockItem {
        switch self {
        case .delete(let i), .move(let i): i
        }
    }
}

extension Area {
    /// Подпись переноса: из портфеля бумага уходит, когда её продали; из «К покупке» — когда купили.
    var moveTitle: String { self == .portfolio ? "Продал → в «К покупке»" : "Купил → в портфель" }
    var moveIcon: String { self == .portfolio ? "arrow.uturn.backward.circle" : "cart.badge.plus" }
}

struct StockActionConfirm: ViewModifier {
    let section: Area
    @Binding var action: StockAction?
    var onDone: () -> Void = {}
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
                                   titleVisibility: .visible, presenting: action) { a in
            switch a {
            case .delete(let item):
                Button("Удалить", role: .destructive) {
                    model.remove([item.ticker], from: section)
                    onDone()
                }
            case .move(let item):
                Button(section.moveTitle) {
                    model.move(item.ticker, from: section)
                    onDone()
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { a in
            switch a {
            case .delete:
                Text(section == .portfolio
                     ? "Бумага исчезнет из портфеля вместе с ценой покупки. Сигналы по ней приходить перестанут."
                     : "Бумага исчезнет из списка «К покупке». Сигналы по ней приходить перестанут.")
            case .move:
                Text(section == .portfolio
                     ? "Бумага уйдёт из портфеля в «К покупке»: вы будете получать сигналы, когда её выгодно купить снова."
                     : "Бумага переедет в «Мой портфель». Укажите потом среднюю цену покупки, чтобы работали стоп-лосс и уровни прибыли.")
            }
        }
    }

    private var title: String {
        guard let action else { return "" }
        let name = action.item.name.isEmpty ? action.item.ticker : action.item.name
        switch action {
        case .delete: return "Удалить \(name)?"
        case .move: return section == .portfolio ? "Продали \(name)?" : "Купили \(name)?"
        }
    }
}

// MARK: - Списки бумаг (карточки)

struct StockGridView: View {
    let section: Area
    @Environment(AppModel.self) private var model
    @State private var editing: EditTarget?
    @State private var detail: DetailID?
    @State private var sort: SortMode = .manual
    @State private var period: TrendPeriod = .month
    @State private var pending: StockAction?

    struct EditTarget: Identifiable {
        let id = UUID()
        let item: StockItem?
        /// Открыть форму как покупку: цена и количество обязательны, бумага уйдёт в портфель.
        var buying = false
    }

    struct DetailID: Identifiable { let id: String }

    enum SortMode: String, CaseIterable, Identifiable {
        case manual = "Как добавлены", entry = "Вход", exit = "Выход", day = "За день", drawdown = "Просадка", signals = "Сигналы"
        var id: Self { self }
    }

    private var sortedRows: [StockRow] {
        let r = model.rows(for: section)
        switch sort {
        case .manual: return r
        case .entry: return r.sorted {
            let a = advice(for: $0), b = advice(for: $1)
            if a.state != b.state { return a.state > b.state }
            return a.score > b.score
        }
        case .exit: return r.sorted {
            let a = $0.exitAdvice?.state ?? .unknown
            let b = $1.exitAdvice?.state ?? .unknown
            if a != b { return a > b }
            return ($0.pnl ?? 0) < ($1.pnl ?? 0)
        }
        case .day: return r.sorted { ($0.snap?.dayChg ?? 0) < ($1.snap?.dayChg ?? 0) }
        case .drawdown: return r.sorted { ($0.snap?.drawdown ?? 0) < ($1.snap?.drawdown ?? 0) }
        case .signals: return r.sorted { $0.signals.count > $1.signals.count }
        }
    }

    private func advice(for row: StockRow) -> EntryAdvice {
        EntryAdvice.evaluate(item: row.item, snap: row.snap, thresholds: model.config.thresholds)
    }

    /// Элементы управления шапки. Если в одну строку не влезают — раскладываем в два слоя.
    private var headerControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                filtersRow
                sortPicker
                addButton
            }
            .frame(minWidth: 800)

            VStack(alignment: .leading, spacing: 12) {
                filtersRow
                HStack(spacing: 12) {
                    sortPicker
                    addButton
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                filtersRow
                sortPicker
                addButton
            }
        }
    }

    /// В портфеле — только валюта; переключатель периода нужен лишь в «К покупке».
    @ViewBuilder
    private var filtersRow: some View {
        HStack(spacing: 12) {
            if section == .portfolio { CurrencySwitch() } else { periodSwitch }
        }
    }

    private var periodSwitch: some View {
        PeriodSwitch(period: $period,
                     help: "За какой период считать изменение цены в таблице. D — день, W — неделя, M — месяц, Y — год, ∞ — всё время.")
    }

    private var sortPicker: some View {
        Picker("Сортировка", selection: $sort) {
            ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .frame(width: 150)
    }

    private var addButton: some View {
        Button { editing = EditTarget(item: nil) } label: {
            Label("Добавить", systemImage: "plus")
        }
        .buttonStyle(.glassProminent)
        .tint(.teal)
        .controlSize(.large)
    }

    var body: some View {
        let rows = sortedRows
        let weights = portfolioWeights(rows)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScreenHeader(title: section == .portfolio ? "Мой портфель" : "К покупке",
                             subtitle: summary(rows)) {
                    headerControls
                }

                if section == .portfolio && !rows.isEmpty {
                    PortfolioSummary(rows: rows)
                }

                if rows.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("Список пуст").font(.title3.bold())
                        Text("Нажмите «Добавить», чтобы начать следить за бумагой.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .glassCard(cornerRadius: 24)
                }

                if section == .watchlist {
                    WatchlistTable(rows: rows,
                                   period: period,
                                   thresholds: model.config.thresholds,
                                   onOpen: { detail = DetailID(id: $0.id) },
                                   onEdit: { editing = EditTarget(item: $0.item) },
                                   onBuy: { move($0.item) },
                                   onDelete: { pending = .delete($0.item) })
                } else {
                    PortfolioTable(rows: rows,
                                   period: .day,
                                   thresholds: model.config.thresholds,
                                   weights: weights,
                                   columns: Set(model.config.settings.portfolioColumns),
                                   onOpen: { detail = DetailID(id: $0.id) },
                                   onEdit: { editing = EditTarget(item: $0.item) },
                                   onSell: { move($0.item) },
                                   onDelete: { pending = .delete($0.item) })
                    // Риск портфеля — под списком бумаг
                    if !rows.isEmpty { PortfolioRiskPanel() }
                }
            }
            .padding(28)
        }
        .sheet(item: $editing) { t in ItemEditor(section: section, original: t.item, buying: t.buying) }
        .sheet(item: $detail) { d in
            StockDetailView(section: section,
                            ticker: d.id,
                            period: section == .watchlist ? period : nil,
                            onEdit: { item in
                                detail = nil
                                editing = EditTarget(item: item)
                            },
                            onBuy: { item in
                                detail = nil
                                editing = EditTarget(item: item, buying: true)
                            })
        }
        .modifier(StockActionConfirm(section: section, action: $pending))
        .onAppear(perform: consumeFocus)
        .onChange(of: model.focusTicker) { _, _ in consumeFocus() }
    }

    /// Покупка: из «К покупке» бумага переезжает в портфель через форму с ценой и количеством.
    private func move(_ item: StockItem) {
        if section == .watchlist {
            editing = EditTarget(item: item, buying: true)
        } else {
            pending = .move(item)
        }
    }

    private func consumeFocus() {
        if let t = model.focusTicker, model.items(section).contains(where: { $0.ticker == t }) {
            detail = DetailID(id: t)
            model.focusTicker = nil
        }
    }

    @ViewBuilder private func menu(for row: StockRow) -> some View {
        Button("Подробнее") { detail = DetailID(id: row.id) }
        Button("Изменить…") { editing = EditTarget(item: row.item) }
        Button(section.moveTitle) { move(row.item) }
        Divider()
        Button("Удалить…", role: .destructive) { pending = .delete(row.item) }
    }

    private func summary(_ rows: [StockRow]) -> String {
        let sig = rows.reduce(0) { $0 + $1.signals.count }
        let changes = rows.compactMap { $0.snap?.dayChg }
        var s = "Бумаг: \(rows.count) · сигналов: \(sig)"
        if !changes.isEmpty {
            s += " · в среднем за день \(Fmt.pct(changes.reduce(0, +) / Double(changes.count)))"
        }
        return s
    }

    /// Доля каждой позиции в портфеле, %. Считается отдельно по каждой валюте отображения,
    /// иначе рубли с долларами складывать нельзя.
    private func portfolioWeights(_ rows: [StockRow]) -> [String: Double] {
        guard section == .portfolio else { return [:] }
        var totals: [String: Double] = [:]
        for r in rows {
            if let v = r.livePositionValue { totals[r.currency ?? "", default: 0] += v }
        }
        var out: [String: Double] = [:]
        for r in rows {
            guard let v = r.livePositionValue, let total = totals[r.currency ?? ""], total > 0 else { continue }
            out[r.id] = v / total * 100
        }
        return out
    }
}

/// Сводка портфеля в деньгах (по каждой валюте отдельно).
struct PortfolioSummary: View {
    let rows: [StockRow]

    private struct Totals: Identifiable {
        let currency: String
        var value = 0.0, day = 0.0, pnl = 0.0, cost = 0.0
        var id: String { currency }
    }

    var body: some View {
        let withPos = rows.filter { $0.livePositionValue != nil }
        let missing = rows.filter { !$0.hasPosition }.map(\.item.ticker)
        let totals = Dictionary(grouping: withPos) { $0.currency ?? "" }
            .map { cur, rs in
                rs.reduce(into: Totals(currency: cur)) { t, r in
                    t.value += r.livePositionValue ?? 0
                    t.day += r.liveDayAbsPosition ?? 0
                    if let p = r.livePnlAbs, let c = r.costValue {
                        t.pnl += p
                        t.cost += c
                    }
                }
            }
            .sorted { $0.value > $1.value }

        // Концентрация и прочие риски — в панели «Риск портфеля» под таблицей.
        VStack(alignment: .leading, spacing: 10) {
            ForEach(totals) { t in
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                    tile("Стоимость портфеля", Fmt.money(t.value, t.currency), nil, .primary)
                    tile("За сегодня", Fmt.money(t.day, t.currency, signed: true),
                         Fmt.pct(t.value - t.day > 0 ? t.day / (t.value - t.day) * 100 : nil), Palette.trend(t.day))
                    tile("Прибыль / убыток", t.cost > 0 ? Fmt.money(t.pnl, t.currency, signed: true) : "—",
                         t.cost > 0 ? Fmt.pct(t.pnl / t.cost * 100) : "укажите цены покупки",
                         t.cost > 0 ? Palette.trend(t.pnl) : .secondary)
                }
            }
            if !missing.isEmpty {
                Label(withPos.isEmpty
                      ? "Укажите количество акций (правый клик → «Изменить…»), чтобы видеть стоимость портфеля и прибыль в деньгах."
                      : "Стоимость и прибыль не считаются — не указано количество акций: \(missing.joined(separator: ", "))",
                      systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func tile(_ title: String, _ value: String, _ sub: String?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let sub { Text(sub).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(color) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22)
    }
}

/// Переключатель валюты отображения портфеля.
struct CurrencySwitch: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker("Валюта", selection: $model.config.settings.displayCurrency) {
            Text("Авто").tag(String?.none)
            Text("$ USD").tag(String?.some("USD"))
            Text("₸ KZT").tag(String?.some("KZT"))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 220)
        .help("В какой валюте показывать цены, стоимость и прибыль. «Авто» — в валюте самой бумаги; пересчёт по текущему курсу.")
    }
}

struct StockCard: View {
    let row: StockRow
    /// Доля позиции в портфеле, %.
    var share: Double? = nil
    @Environment(AppModel.self) private var model

    private var tint: Color? {
        if row.signals.contains(where: { $0.kind == .warn }) { return Kind.warn.color.opacity(0.10) }
        if row.signals.contains(where: { $0.kind == .risk }) { return Kind.risk.color.opacity(0.10) }
        if row.signals.contains(where: { $0.kind == .buy }) { return Kind.buy.color.opacity(0.08) }
        return nil
    }

    private var kinds: [Kind] {
        Array(Set(row.signals.map(\.kind))).sorted { $0.order < $1.order }
    }

    private var advice: EntryAdvice {
        EntryAdvice.evaluate(item: row.item, snap: row.snap, thresholds: model.config.thresholds)
    }

    /// Изменение за 3 месяца — для цвета спарклайна.
    private var trend3m: Double? {
        guard let s = row.snap, s.closes.count > 63 else { return row.snap?.monthChg }
        return s.price - s.closes[s.closes.count - 63]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                TickerLogo(item: row.item, size: 34)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.displayName).font(.headline).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(row.item.ticker).font(.caption.monospaced()).foregroundStyle(.secondary)
                        if let s = row.snap, s.closes.count < 200 {
                            Text(s.closes.count < 60 ? "IPO · \(s.closes.count) дн." : "мало истории")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color.purple.opacity(0.18), in: .capsule)
                                .help("Истории торгов меньше 200 дней: часть индикаторов (SMA200, RSI) пока недоступна")
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    EntryBadge(advice: advice, compact: true, showsPrefix: true,
                               label: row.section == .portfolio ? "Докупка" : "Вход")
                    if !kinds.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(kinds, id: \.self) { k in
                                Image(systemName: k.symbol)
                                    .font(.caption)
                                    .foregroundStyle(k.color)
                                    .frame(width: 24, height: 24)
                                    .background(k.color.opacity(0.18), in: .circle)
                                    .help(k.title)
                            }
                        }
                    }
                }
            }

            HStack(alignment: .firstTextBaseline) {
                if let s = row.snap {
                    Text(Fmt.num(row.displayPrice ?? s.price))
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(row.currency ?? "").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("нет данных").font(.title3).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    ChangePill(value: row.snap?.dayChg)
                    if let s = row.snap {
                        Text(Fmt.money(row.displayDayAbs, row.currency, signed: true))
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.trend(s.dayAbs))
                            .help("Изменение цены одной акции за день")
                    }
                }
            }

            if let s = row.snap {
                Sparkline(values: s.tail(63), color: Palette.trend(trend3m))
                    .frame(height: 50)
            } else {
                Color.clear.frame(height: 50)
            }

            if row.section == .portfolio, let value = row.positionValue {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shareText).font(.caption2)
                            .foregroundStyle(isHeavyShare ? Kind.risk.color : .secondary)
                        Text(Fmt.money(value, row.currency)).font(.callout.weight(.semibold)).monospacedDigit()
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Сегодня").font(.caption2).foregroundStyle(.secondary)
                        Text(Fmt.money(row.dayAbsPosition, row.currency, signed: true))
                            .font(.callout.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(Palette.trend(row.dayAbsPosition))
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Прибыль").font(.caption2).foregroundStyle(.secondary)
                        Text(Fmt.money(row.pnlAbs, row.currency, signed: true))
                            .font(.callout.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(row.pnlAbs == nil ? Color.secondary : Palette.trend(row.pnlAbs))
                            .help(row.pnlAbs == nil ? "Укажите среднюю цену покупки" : "Прибыль/убыток от средней цены покупки")
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 14))
            } else if row.section == .portfolio {
                Label("Количество акций не указано — позиция не входит в сводку", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 14))
                    .help("Правый клик → «Изменить…» → «Количество акций»")
            }

            HStack(spacing: 8) {
                Metric(title: "Неделя", value: Fmt.pct(row.snap?.weekChg), color: Palette.trend(row.snap?.weekChg))
                Metric(title: "От 52-нед.", value: Fmt.pct(row.snap?.drawdown, 0))
                    .help("Насколько цена ниже 52-недельного максимума. Это не прибыль и не убыток от вашей цены покупки.")
                VStack(alignment: .leading, spacing: 2) {
                    Text("RSI").font(.caption2).foregroundStyle(.secondary)
                    RSIValue(value: row.snap?.rsi,
                             overbought: model.config.thresholds.rsiOverbought,
                             oversold: model.config.thresholds.rsiOversold,
                             font: .callout.weight(.medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Перекупленность/перепроданность за 14 дней. Выше \(Int(model.config.thresholds.rsiOverbought)) — перегрето (красным), ниже \(Int(model.config.thresholds.rsiOversold)) — перепродано (зелёным).")
                if row.section == .portfolio {
                    Metric(title: "P&L", value: Fmt.pct(row.pnl, 0), color: row.pnl == nil ? .primary : Palette.trend(row.pnl))
                        .help("Прибыль или убыток от вашей средней цены покупки, а не от исторического максимума.")
                } else {
                    Metric(title: "Цель", value: row.item.targetPrice.map { Fmt.num($0) } ?? "—")
                }
            }

            if let vs = row.vsMarketMonth {
                HStack(spacing: 5) {
                    Image(systemName: vs >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption2.weight(.bold))
                    Text("К рынку за месяц: \(Fmt.pct(vs, 0)) п.п.")
                }
                .font(.caption)
                .foregroundStyle(Palette.trend(vs))
                .help("Насколько бумага обогнала индекс за последний месяц. Плюс — лучше рынка, минус — хуже.")
            }
        }
        .glassCard(cornerRadius: 24, tint: tint, interactive: true)
        .contentShape(.rect(cornerRadius: 24))
    }

    private var shareText: String {
        var s = "Позиция · \(Fmt.shares(row.item.shares)) шт"
        if let share { s += " · \(Fmt.num(share, 0))% портфеля" }
        return s
    }

    private var isHeavyShare: Bool { (share ?? 0) > 40 }
}

// MARK: - Подробно о бумаге

struct StockDetailView: View {
    let section: Area
    let ticker: String
    /// Период, выбранный в таблице «К покупке»: график откроется на нём же.
    var period: TrendPeriod? = nil
    var onEdit: (StockItem) -> Void
    var onBuy: (StockItem) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pending: StockAction?
    @State private var news: [NewsItem] = []
    @State private var sectorName: String?
    @State private var sectorSnap: Snapshot?
    @State private var loadingReason = false

    var body: some View {
        let row = model.rows(for: section).first { $0.id == ticker }
        VStack(alignment: .leading, spacing: 0) {
            if let row {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top, spacing: 12) {
                            TickerLogo(item: row.item, size: 42)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.displayName).font(.system(size: 26, weight: .bold, design: .rounded))
                                Text("\(row.item.ticker) · \(section.title)").foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                Text(headerPrice(row)).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                                    .hoverTip(tip(.price))
                                HStack(spacing: 8) {
                                    if let abs = headerDayAbs(row) {
                                        Text(Fmt.money(abs, row.currency, signed: true))
                                            .font(.callout.weight(.medium)).monospacedDigit()
                                            .foregroundStyle(Palette.trend(abs))
                                    }
                                    ChangePill(value: headerDayChg(row))
                                }
                                .hoverTip(tip(.dayChange))
                                if let live = row.live {
                                    let status = liveStatus(row, live)
                                    VStack(alignment: .trailing, spacing: 2) {
                                        if live.extendedPrice != nil {
                                            Text("закрытие \(Fmt.money(live.price * row.quoteToDisplay, row.currency)) \(Fmt.pct(live.dayChg, 1))")
                                                .font(.caption2)
                                                .monospacedDigit()
                                                .foregroundStyle(.secondary)
                                        }
                                        HStack(spacing: 5) {
                                            Circle().fill(status.color).frame(width: 5, height: 5)
                                            Text(status.text)
                                            Button {
                                                Task { await model.refreshLiveQuotes() }
                                            } label: {
                                                Image(systemName: "arrow.clockwise")
                                            }
                                            .buttonStyle(.plain)
                                            .help("Обновить цену сейчас")
                                        }
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    }
                                    .hoverTip(liveTip(row))
                                }
                            }
                        }

                        if let s = row.snap {
                            PriceChart(snap: s,
                                       currency: row.meta?.currency ?? "",
                                       historyTicker: AppModel.historyTicker(row.item),
                                       initialPeriod: period ?? .year)
                                .padding(16)
                                .glassEffect(.regular, in: .rect(cornerRadius: 22))

                            GlassEffectContainer(spacing: 8) {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                                    tile("Неделя", Fmt.pct(s.weekChg), Palette.trend(s.weekChg))
                                        .hoverTip(tip(.weekChange))
                                    tile("Месяц", Fmt.pct(s.monthChg), Palette.trend(s.monthChg))
                                        .hoverTip(tip(.monthChange))
                                    tile("От 52-нед. макс.", Fmt.pct(s.drawdown, 0))
                                        .hoverTip(tip(.drawdown))
                                    tile("52-нед. максимум", Fmt.num(s.high52w))
                                        .hoverTip(tip(.high52w))
                                    rsiTile(s)
                                    tile("К SMA200", Fmt.pct(s.aboveSMA200, 0), Palette.trend(s.aboveSMA200))
                                        .hoverTip(tip(.aboveSMA200))
                                    tile("К рынку, 1М", row.vsMarketMonth.map { Fmt.pct($0, 0) } ?? "—", Palette.trend(row.vsMarketMonth))
                                        .hoverTip(tip(.vsMarketMonth))
                                    tile("К рынку, 3М", row.vsMarket3M.map { Fmt.pct($0, 0) } ?? "—", Palette.trend(row.vsMarket3M))
                                        .hoverTip(tip(.vsMarket3M))
                                    tile("Объём к среднему", s.volRatio.map { String(format: "×%.1f", $0) } ?? "—")
                                        .hoverTip(tip(.volumeRatio))
                                    volatilityTile(s)
                                    if section == .portfolio {
                                        tile("Цена покупки",
                                             row.displayAvgPrice.map { Fmt.money($0, row.currency) }
                                             ?? row.item.avgPrice.map { Fmt.money($0, row.item.purchaseCurrency ?? row.quoteCurrency) }
                                             ?? "—")
                                            .hoverTip(tip(.purchasePrice))
                                        tile("P&L от покупки", Fmt.pct(row.pnl, 0), row.pnl == nil ? .primary : Palette.trend(row.pnl))
                                            .hoverTip(tip(.pnl))
                                        if row.hasPosition {
                                            tile("Позиция, \(Fmt.shares(row.item.shares)) шт", Fmt.money(row.positionValue, row.currency))
                                                .hoverTip(tip(.positionValue))
                                            tile("Позиция за сегодня", Fmt.money(row.dayAbsPosition, row.currency, signed: true),
                                                 Palette.trend(row.dayAbsPosition))
                                                .hoverTip(tip(.dayPnl))
                                            tile("Прибыль / убыток", Fmt.money(row.pnlAbs, row.currency, signed: true),
                                                 row.pnlAbs == nil ? .secondary : Palette.trend(row.pnlAbs))
                                                .hoverTip(tip(.pnlAbs))
                                            tile("Вложено", Fmt.money(row.costValue, row.currency))
                                                .hoverTip(tip(.invested))
                                        }
                                    } else {
                                        tile("Целевая цена", row.item.targetPrice.map { Fmt.num($0) } ?? "—")
                                            .hoverTip(tip(.target))
                                    }
                                }
                            }
                        }

                        if let s = row.snap, let trend = s.trendSummary {
                            Label(trend, systemImage: trendIcon(s))
                                .font(.callout)
                                .foregroundStyle(trendColor(s))
                                .hoverTip(tip(.trend))
                                .padding(.horizontal, 4)
                        }

                        if let s = row.snap {
                            EntryPanel(advice: EntryAdvice.evaluate(
                                            item: row.item,
                                            snap: s,
                                            thresholds: model.config.thresholds),
                                       title: section == .portfolio ? "Готовность к докупке" : "Готовность к покупке",
                                       label: section == .portfolio ? "Докупка" : "Вход")
                                .padding(.horizontal, 4)
                            if section == .portfolio, let exit = row.exitAdvice {
                                ExitPanel(advice: exit)
                                    .padding(.horizontal, 4)
                            }
                            TrendExplainer(snap: s, section: section, currency: row.meta?.currency ?? "")
                                .padding(.horizontal, 4)
                            if let liq = s.liquidity {
                                LiquidityBlock(liquidity: liq,
                                               positionValue: section == .portfolio
                                                   ? (row.item.shares.map { $0 * s.price })
                                                   : nil)
                                    .padding(.horizontal, 4)
                            }
                        }

                        if row.snap != nil {
                            ReasonBlock(row: row,
                                        market: model.snapshots[model.config.settings.benchmark],
                                        sector: sectorSnap,
                                        sectorName: sectorName,
                                        news: news,
                                        loading: loadingReason)
                        }

                        if row.item.exchange == .kase {
                            Label("Цена — с KASE в тенге. Форма графика и индикаторы считаются по истории GDR/ADR на Yahoo, поэтому будни и праздники там лондонские/американские.",
                                  systemImage: "building.columns")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        if section == .portfolio, let k = row.item.quoteRatio, k != 1 {
                            Label("Котировка \(row.item.ticker) — за бумагу из \(Fmt.shares(k)) акций; цены и позиция показаны за одну вашу акцию.",
                                  systemImage: "square.stack.3d.up")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        if section == .portfolio, let pc = row.item.purchaseCurrency, let q = row.quoteCurrency, pc != q {
                            Label(model.rate(from: q, to: pc).map {
                                      "Цена покупки в \(pc), котировка в \(q). Пересчёт по текущему курсу: 1 \(q) = \(Fmt.num($0)) \(pc)."
                                  } ?? "Цена покупки в \(pc), курс \(q)/\(pc) пока недоступен.",
                                  systemImage: "arrow.left.arrow.right.circle")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }

                        if !row.signals.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Сигналы").font(.headline)
                                ForEach(row.signals) { CompactSignal(signal: $0, isNew: model.newKeys.contains($0.key)) }
                            }
                        }

                        AIAdviceBlock(row: row,
                                      market: model.snapshots[model.config.settings.benchmark],
                                      sector: sectorSnap,
                                      sectorName: sectorName,
                                      news: news,
                                      loading: loadingReason)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 12)
                }

                Divider()

                HStack {
                    Button(role: .destructive) { pending = .delete(row.item) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.glass)
                    .tint(.red)
                    .controlSize(.small)
                    .help("Удалить бумагу из списка")
                    .accessibilityLabel("Удалить")

                    Link(destination: URL(string: "https://finance.yahoo.com/quote/\(row.item.ticker)")!) {
                        Label("Yahoo Finance", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.glass)
                    Button { onEdit(row.item) } label: { Label("Изменить", systemImage: "pencil") }
                        .buttonStyle(.glass)
                    Button {
                        if section == .watchlist { onBuy(row.item) } else { pending = .move(row.item) }
                    } label: { Label(section.moveTitle, systemImage: section.moveIcon) }
                        .buttonStyle(.glass)
                        .help(section == .portfolio ? "Продали? Бумага уйдёт в «К покупке», позиция сбросится"
                                                    : "Купили? Введите цену и количество — бумага переедет в портфель")
                    Spacer()
                    Button("Готово") { dismiss() }
                        .buttonStyle(.glassProminent)
                        .tint(.teal)
                        .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Бумага не найдена").foregroundStyle(.secondary)
                    Button("Закрыть") { dismiss() }
                }
                .padding(24)
            }
        }
        .frame(width: 820, height: 720)
        .onExitCommand { dismiss() }
        .modifier(StockActionConfirm(section: section, action: $pending) { dismiss() })
        .task(id: ticker) { await loadReason() }
    }

    // MARK: Живая цена

    private func liveStatus(_ row: StockRow, _ live: LiveQuote) -> (text: String, color: Color) {
        let time = liveTime(live.time)
        if row.item.exchange == .kase {
            let trading = live.phase == .some(.regular)
            return (trading ? "KASE · торги · \(time)" : "KASE · закрыт · \(time)",
                    trading ? Palette.up : .secondary)
        }
        switch live.phase {
        case .some(.regular): return ("торги · \(time)", Palette.up)
        case .some(.pre): return ("премаркет", Kind.risk.color)
        case .some(.post): return ("послеторги", Kind.risk.color)
        case .some(.closed): return ("закрыт · \(time)", .secondary)
        case .none: return ("цена на \(time)", .secondary)
        }
    }

    private func liveTime(_ d: Date) -> String {
        Calendar.current.isDateInToday(d)
            ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(date: .abbreviated, time: .shortened)
    }

    private func headerPrice(_ row: StockRow) -> String {
        guard let p = row.livePrice else { return row.priceText }
        return Fmt.money(p, row.currency)
    }

    private func headerDayAbs(_ row: StockRow) -> Double? { row.liveDayAbs }

    private func headerDayChg(_ row: StockRow) -> Double? { row.liveDayChg }

    private func liveTip(_ row: StockRow) -> String {
        row.item.exchange == .kase
            ? "Цена с сайта KASE, обновляется раз в минуту. Сессия — 11:30–17:00 по Алматы, по будням; вне сессии новых сделок нет, поэтому цена не меняется. Остальные показатели — по дневным данным последней проверки."
            : "Цена из Yahoo, обновляется раз в минуту; биржевые данные могут запаздывать до ~15 минут. В премаркет и после закрытия регулярная цена не меняется — цена расширенной сессии показана отдельной строкой. Остальные показатели — по дневным данным последней проверки."
    }

    /// Сектор и новости подтягиваем только когда открыли карточку, чтобы не грузить
    /// сеть на каждой плановой проверке.
    private func loadReason() async {
        guard let item = model.items(section).first(where: { $0.ticker == ticker }) else { return }
        let searchTicker = item.exchange == .kase ? (KaseClient.yahooProxy[item.ticker] ?? item.ticker) : item.ticker
        loadingReason = true
        defer { loadingReason = false }

        let info = await TickerSearch.info(for: searchTicker, item: item)
        sectorName = info.sector
        news = info.news
        if let etf = SectorETF.etf(for: info.sector),
           let d = try? await YahooClient.fetch(etf) {
            sectorSnap = TA.snapshot(ticker: etf, bars: d.bars)
        }
    }

    /// Подсказка из общей справки: что это, как считается, на что влияет.
    private func tip(_ id: ParamID) -> String {
        ParamGuide.tip(id, model.config.thresholds)
    }

    private func trendIcon(_ s: Snapshot) -> String {
        switch s.trendState {
        case 1: return "arrow.up.right"
        case -1: return "arrow.down.right"
        default: return "arrow.left.arrow.right"
        }
    }

    private func trendColor(_ s: Snapshot) -> Color {
        switch s.trendState {
        case 1: return Palette.trend(1)
        case -1: return Kind.risk.color
        default: return .secondary
        }
    }

    private func tile(_ title: String, _ value: String, _ color: Color = .primary) -> some View {        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    /// RSI с подписью зоны: тот же цветовой язык, что и в карточках списка.
    private func rsiTile(_ s: Snapshot) -> some View {
        let over = model.config.thresholds.rsiOverbought
        let under = model.config.thresholds.rsiOversold
        let hot = s.rsi.map { $0 >= over } ?? false
        let cold = s.rsi.map { $0 <= under } ?? false
        let color = Palette.rsi(s.rsi, overbought: over, oversold: under)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text("RSI (14)").font(.caption).foregroundStyle(.secondary)
                if hot || cold {
                    Text(hot ? "перегрев" : "перепродан")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(color.opacity(0.16), in: .capsule)
                }
            }
            RSIValue(value: s.rsi,
                     overbought: over,
                     oversold: under,
                     font: .system(.title3, design: .rounded).weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .hoverTip(tip(.rsi))
    }

    /// Волатильность: годовой разброс цены. Высокая и очень высокая подписаны словами —
    /// чтобы число не выглядело безобидным.
    private func volatilityTile(_ s: Snapshot) -> some View {
        let band = s.volatilityBand
        let dangerous = (band ?? .calm) >= .high
        let color: Color
        switch band {
        case .some(.extreme): color = Kind.risk.color
        case .some(.high): color = .orange
        default: color = .primary
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text("Волатильность").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Text(s.volatility.map { String(format: "%.0f%%", $0) } ?? "—")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                if dangerous, let band {
                    Text(band.title)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(color.opacity(0.16), in: .capsule)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .hoverTip(tip(.volatility))
    }
}

// MARK: - Редактор бумаги

struct ItemEditor: View {
    let section: Area
    let original: StockItem?
    /// Покупка: бумага переезжает из «К покупке» в портфель, цена и количество спрашиваются сразу.
    var buying = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var exchange: Exchange = .world
    @State private var ticker = ""
    @State private var price = ""
    @State private var shares = ""
    @State private var buyTarget = ""
    @State private var busy = false
    @State private var error: String?
    @State private var suggestions: [TickerSuggestion] = []
    @State private var kaseInstruments: [TickerSuggestion] = []
    @State private var pickedName = ""
    @FocusState private var tickerFocused: Bool

    /// Спрашиваем ли позицию (цена покупки + количество) или только цель.
    private var isPosition: Bool { buying || section == .portfolio }
    private var targetSection: Area { buying ? .portfolio : section }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    Picker("Биржа", selection: $exchange) {
                        ForEach(Exchange.allCases) { e in
                            Text("\(e.title) · \(e.symbol)").tag(e)
                        }
                    }
                    .pickerStyle(.segmented)
                    TextField("Тикер", text: $ticker, prompt: Text("например, \(exchange.prompt)"))
                        .focused($tickerFocused)
                        .task(id: "\(exchange.rawValue)|\(tickerFocused)|\(ticker)") { await refreshSuggestions() }
                    if tickerFocused && !suggestions.isEmpty {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(suggestions) { suggestionRow($0) }
                            }
                        }
                        .frame(maxHeight: 190)
                    }
                    TextField(isPosition ? "Средняя цена покупки, \(exchange.symbol)"
                                         : "Целевая цена, \(exchange.symbol)",
                              text: $price, prompt: Text(isPosition ? "например, \(exchange.symbol == "₸" ? "5 200" : "180")" : "необязательно"))
                    if isPosition {
                        TextField("Количество акций", text: $shares,
                                  prompt: Text("например, 10"))
                        TextField("Цена докупки, \(exchange.symbol)", text: $buyTarget,
                                  prompt: Text("необязательно — сообщу, когда дойдёт"))
                    }
                } header: {
                    Text(headerTitle).font(.title3.bold())
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isPosition
                             ? "С ценой покупки работают сигналы о стоп-лоссе и уровнях прибыли. С количеством акций видно стоимость позиции и прибыль в деньгах."
                             : "Когда цена опустится до целевой, придёт уведомление.")
                        Text(exchange == .kase
                             ? "KASE — цена в тенге прямо с биржи (KZAP, HSBK, AIRA, KSPI). Индикаторы считаются по истории GDR на Yahoo, если она есть."
                             : "Мировая — цена в валюте котировки Yahoo, обычно в долларах (AAPL, NVDA, KAP.IL).")
                        Text("Название подставится автоматически.")
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            HStack {
                if busy { ProgressView().controlSize(.small); Text("Проверяю тикер…").font(.caption) }
                if buying {
                    Button("Перенести без позиции") { plainMove() }
                        .buttonStyle(.glass)
                        .help("Просто перенести в портфель, не указывая цену и количество")
                }
                Spacer()
                Button("Отмена") { dismiss() }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle) { Task { await save() } }
                    .buttonStyle(.glassProminent)
                    .tint(.teal)
                    .keyboardShortcut(.defaultAction)
                    .disabled(ticker.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            .controlSize(.large)
            .padding()
        }
        .frame(width: 460, height: 560)
        .onAppear {
            guard let o = original else { return }
            exchange = o.exchange
            ticker = o.ticker
            let p = isPosition ? o.avgPrice : o.targetPrice
            if let p {
                price = String(p)
            } else if buying, let current = model.snapshots[o.ticker]?.price {
                price = String(format: "%.2f", current)   // подставляем текущую цену как цену покупки
            }
            shares = o.shares.map { Fmt.shares($0) } ?? ""
            buyTarget = o.targetPrice.map { String($0) } ?? ""
        }
    }

    private var headerTitle: String {
        if buying { return "Купил \(original?.ticker ?? "")" }
        if original == nil { return section == .portfolio ? "Добавить в портфель" : "Добавить в «К покупке»" }
        return "Изменить \(original!.ticker)"
    }

    private var saveTitle: String {
        if buying { return "Купить" }
        return original == nil ? "Добавить" : "Сохранить"
    }

    /// Перенос в портфель без указания позиции.
    private func plainMove() {
        guard let item = original else { return }
        model.move(item.ticker, from: .watchlist)
        dismiss()
    }

    private func refreshSuggestions() async {
        guard tickerFocused else { suggestions = []; return }
        let query = ticker.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { suggestions = []; return }

        if exchange == .kase {
            if kaseInstruments.isEmpty { kaseInstruments = await KaseClient.instruments() }
            guard !Task.isCancelled else { return }
            let needle = query.uppercased()
            suggestions = kaseInstruments
                .filter { $0.ticker.hasPrefix(needle) || $0.name.uppercased().contains(needle) }
                .prefix(8).map { $0 }
        } else {
            try? await Task.sleep(for: .milliseconds(250))   // пауза, пока печатают
            guard !Task.isCancelled else { return }
            let found = await TickerSearch.yahoo(query)
            guard !Task.isCancelled else { return }
            suggestions = Array(found.prefix(8))
        }
    }

    private func suggestionRow(_ s: TickerSuggestion) -> some View {
        Button {
            ticker = s.ticker
            pickedName = s.name
            suggestions = []
            tickerFocused = false
        } label: {
            HStack(spacing: 8) {
                Text(s.ticker).font(.callout.weight(.semibold)).monospaced()
                Text(s.name).font(.callout).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                Text(s.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Добавить \(s.ticker) — \(s.name)")
    }

    private func save() async {
        let t = ticker.trimmingCharacters(in: .whitespaces).uppercased()
        let p = Fmt.parse(price)
        if !price.trimmingCharacters(in: .whitespaces).isEmpty && p == nil {
            error = "Цена должна быть числом."
            return
        }
        let q = Fmt.parse(shares.replacingOccurrences(of: " ", with: ""))
        if isPosition && !shares.trimmingCharacters(in: .whitespaces).isEmpty && (q == nil || q! < 0) {
            error = "Количество акций должно быть положительным числом."
            return
        }
        let targetValue = Fmt.parse(buyTarget)
        if isPosition && !buyTarget.trimmingCharacters(in: .whitespaces).isEmpty && (targetValue == nil || targetValue! <= 0) {
            error = "Цена докупки должна быть положительным числом."
            return
        }
        if buying && (q ?? 0) <= 0 {
            error = "Укажите количество акций — без него позиция не появится в сводке."
            return
        }
        var item = original ?? StockItem(ticker: t)
        item.ticker = t
        item.exchange = exchange
        if item.name.isEmpty { item.name = pickedName }
        if isPosition {
            item.avgPrice = p
            item.shares = (q ?? 0) > 0 ? q : nil
            item.targetPrice = targetValue        // цена докупки, если задана
        } else {
            item.targetPrice = p
        }

        if buying {
            // покупка: бумага уходит из «К покупке» в портфель
            var gone = Set([t])
            if let old = original?.ticker { gone.insert(old) }
            model.remove(gone, from: .watchlist)
            model.upsert(item, in: .portfolio)
            dismiss()
            Task { await model.check() }
            return
        }

        // Одна бумага не должна жить в двух списках: иначе по ней идут два набора сигналов
        // («покупай» и «осторожно») одновременно — это и путает.
        let other: Area = targetSection == .portfolio ? .watchlist : .portfolio
        if model.items(other).contains(where: { $0.ticker == t }) {
            error = "\(t) уже есть в \(other == .portfolio ? "«Мой портфель»" : "«К покупке»") — перенесите её оттуда или удалите."
            return
        }

        if original == nil {
            if model.items(targetSection).contains(where: { $0.ticker == t }) {
                error = "\(t) уже есть в этом списке."
                return
            }
            busy = true
            do {
                if exchange == .kase {
                    let quotes = try await KaseClient.fetchQuotes(for: [t])
                    guard let kq = quotes[t] else { throw KaseClient.FetchError.noData }
                    if item.name.isEmpty { item.name = kq.name ?? t }
                } else {
                    let d = try await YahooClient.fetch(t, range: "5d")
                    if d.bars.isEmpty { throw YahooClient.FetchError.noData }
                    if item.name.isEmpty { item.name = d.meta.name ?? t }
                }
            } catch {
                busy = false
                self.error = exchange == .kase
                    ? "Не удалось найти «\(t)» на KASE. Проверьте тикер."
                    : "Не удалось найти «\(t)» на Yahoo Finance. Проверьте тикер."
                return
            }
        } else if original!.ticker != t {
            model.remove([original!.ticker], from: targetSection)   // переименование
        }
        model.upsert(item, in: targetSection)
        dismiss()
        Task { await model.check() }
    }
}

// MARK: - Рынок

struct MarketView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.config.settings
        let items = s.indices + (s.vix.isEmpty ? [] : [IndexItem(ticker: s.vix, name: "VIX · индекс страха")])
        let sigs = model.signals(for: .market)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScreenHeader(title: "Рынок", subtitle: "Фон для решений: падает бумага или весь рынок")

                VStack(spacing: 0) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                        ForEach(items) { idx in
                            IndexCard(item: idx, snap: model.snapshots[idx.ticker], isVix: idx.ticker == s.vix,
                                      panic: model.config.thresholds.vixPanic)
                        }
                    }
                }

                if !sigs.isEmpty {
                    Text("Сигналы рынка").font(.title3.bold())
                    ForEach(sigs) { SignalCard(signal: $0, isNew: model.newKeys.contains($0.key)) }
                }

                Text("Если падает одна бумага, а рынок стоит, скорее всего, проблема в компании. Если падает весь рынок, это общая волна. Для долгосрочного инвестора коррекция рынка (−10%) и паника (VIX выше 30) исторически были хорошим временем для покупок частями.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 20)
            }
            .padding(28)
        }
    }
}

struct IndexCard: View {
    let item: IndexItem
    let snap: Snapshot?
    let isVix: Bool
    let panic: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(item.name).font(.headline)
                Spacer()
                ChangePill(value: snap?.dayChg)
            }
            Text(Fmt.num(snap?.price, isVix ? 1 : 0))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
            if let s = snap {
                let chg = s.closes.count > 126 ? s.price - s.closes[s.closes.count - 126] : 0
                // для VIX рост = страх, поэтому цвет инвертируем
                Sparkline(values: s.tail(126), color: Palette.trend(isVix ? -chg : chg))
                    .frame(height: 64)
                HStack(spacing: 8) {
                    if isVix {
                        Metric(title: "Состояние", value: s.price >= panic ? "Паника" : (s.price >= 20 ? "Нервно" : "Спокойно"),
                               color: s.price >= panic ? .red : (s.price >= 20 ? .orange : .green))
                        Metric(title: "Неделя", value: Fmt.pct(s.weekChg))
                    } else {
                        Metric(title: "Неделя", value: Fmt.pct(s.weekChg), color: Palette.trend(s.weekChg))
                        Metric(title: "Месяц", value: Fmt.pct(s.monthChg), color: Palette.trend(s.monthChg))
                        Metric(title: "От макс.", value: Fmt.pct(s.drawdown, 0))
                        Metric(title: "К SMA200", value: Fmt.pct(s.aboveSMA200, 0), color: Palette.trend(s.aboveSMA200))
                    }
                }
            }
        }
        .glassCard(cornerRadius: 24)
    }
}

// MARK: - История

struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let list = Array(model.history.reversed())
        let days = Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date) }
        let keys = days.keys.sorted(by: >)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScreenHeader(title: "История", subtitle: "Все отправленные уведомления")
                if list.isEmpty {
                    Text("Пока пусто: здесь появятся отправленные уведомления.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                        .glassCard(cornerRadius: 24)
                }
                ForEach(keys, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        ForEach(days[day] ?? []) { h in
                            SignalCard(signal: h.signal, date: h.date)
                        }
                    }
                }
            }
            .padding(28)
        }
    }
}

// MARK: - Настройки

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = false
    @State private var loginError: String?
    @State private var aiTesting = false
    @State private var aiTestResult: String?
    @State private var aiTestFailed = false

    /// Без app-бандла (запуск из Xcode) SMAppService недоступен.
    private var hasAppBundle: Bool { Bundle.main.bundleIdentifier != nil }

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Проверка") {
                Picker("Проверять рынок", selection: $model.config.settings.checkIntervalHours) {
                    Text("каждый час").tag(1.0)
                    Text("каждые 2 часа").tag(2.0)
                    Text("каждые 3 часа").tag(3.0)
                    Text("каждые 6 часов").tag(6.0)
                }
                Toggle("Запускать при входе в систему", isOn: $launchAtLogin)
                    .disabled(!hasAppBundle)
                    .help(hasAppBundle ? "Добавить приложение в объекты входа macOS"
                                       : "Доступно только у установленного приложения: соберите через build.sh --install")
                    .onChange(of: launchAtLogin) { _, on in
                        guard hasAppBundle else {
                            launchAtLogin = false
                            loginError = "Автозапуск работает только у установленного приложения (/Applications)."
                            return
                        }
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                    }
                if let loginError { Text(loginError).foregroundStyle(.red).font(.caption) }
            }

            Section("Уведомления") {
                HStack {
                    Button("Тестовое уведомление") {
                        Task { model.notificationsDenied = !(await Notifier.shared.sendTest()) }
                    }
                    .disabled(!Notifier.shared.isAvailable)
                    Button("Настройки уведомлений macOS…") { Notifier.openSystemSettings() }
                }
                .buttonStyle(.glass)
                if !Notifier.shared.isAvailable {
                    Text("Приложение запущено без app-бандла (например, из Xcode): уведомления и автозапуск недоступны. Для реального запуска соберите его через build.sh --install.")
                        .foregroundStyle(.orange).font(.caption)
                } else if model.notificationsDenied {
                    Text("Уведомления запрещены. Включите их для Stocks Monitor в настройках macOS.")
                        .foregroundStyle(.orange).font(.caption)
                }
                Button("Отправить уведомления по всем текущим сигналам заново") { model.resetNotified() }
                    .buttonStyle(.glass)
            }

            Section {
                SecureField("API-ключ Claude (sk-ant-…)", text: $model.config.settings.ai.apiKey)
                Picker("Модель", selection: $model.config.settings.ai.model) {
                    ForEach(AIModels.choices) { choice in
                        Text(choice.title).tag(choice.id)
                    }
                    if !AIModels.choices.contains(where: { $0.id == model.config.settings.ai.model }) {
                        Text("Своя: \(model.config.settings.ai.model)").tag(model.config.settings.ai.model)
                    }
                }
                TextField("ID модели (если её нет в списке)", text: $model.config.settings.ai.model)
                HStack(spacing: 10) {
                    Button("Проверить подключение") { Task { await testAI() } }
                        .buttonStyle(.glass)
                        .disabled(aiTesting || model.config.settings.ai.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if aiTesting { ProgressView().controlSize(.small) }
                    if let aiTestResult {
                        Text(aiTestResult)
                            .font(.caption)
                            .foregroundStyle(aiTestFailed ? Color.red : Color.green)
                            .lineLimit(2)
                    }
                }
                Link("Получить ключ в Claude Console", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                    .font(.caption)
            } header: {
                Text("Анализ с AI (Claude)")
            } footer: {
                Text("Ключ хранится локально в config.json. По кнопке в карточке бумаги в Anthropic уходят цифры, сигналы и заголовки новостей по этой бумаге; заключение сохраняется до следующего ручного запроса. Модель влияет на глубину и стоимость запроса.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                field("Падение за день, %", $model.config.thresholds.dayDropPct)
                field("Рост за день, %", $model.config.thresholds.dayJumpPct)
                field("Падение за неделю, %", $model.config.thresholds.weekDropPct)
                field("Аномальный объём, × к среднему", $model.config.thresholds.volumeSpikeRatio)
            } header: {
                Text("Бумаги: резкие движения")
            } footer: {
                Text("Падение за день считается от закрытия предыдущего торгового дня, а не от цены покупки.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Бумаги: тренд и оценка") {
                field("RSI: перекупленность от", $model.config.thresholds.rsiOverbought)
                field("RSI: перепроданность до", $model.config.thresholds.rsiOversold)
                field("Перегрев: выше SMA200 на, %", $model.config.thresholds.overheatAboveSMA200Pct)
                levels("Уровни просадки от максимума, %", $model.config.thresholds.drawdownLevels)
            }
            Section {
                field("Волатильность: повышенный риск от, %", $model.config.thresholds.volatilityHighPct)
                field("Всплеск волатильности, × к годовой", $model.config.thresholds.volatilitySpikeRatio)
            } header: {
                Text("Бумаги: волатильность")
            } footer: {
                Text("Первое — с какого годового разброса светофор снижает балл. Второе — во сколько раз месячный разброс должен превысить годовой, чтобы пришёл сигнал «Волатильность выросла».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                field("Стоп-лосс: убыток, %", $model.config.thresholds.stopLossPct)
                levels("Уровни прибыли, %", $model.config.thresholds.profitLevels)
            } header: {
                Text("Портфель: цена покупки")
            } footer: {
                Text("Эти пороги считаются от вашей средней цены покупки, а не от вчерашнего закрытия.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)],
                          alignment: .leading, spacing: 8) {
                    ForEach(PortfolioColumn.selectable) { column in
                        Toggle(column.title, isOn: columnBinding(column))
                            .toggleStyle(.checkbox)
                    }
                }
            } header: {
                Text("Портфель: что показывать в таблице")
            } footer: {
                Text("Настройка действует только на «Мой портфель». Чем больше колонок, тем шире таблица — на узком окне появится горизонтальная прокрутка.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Рынок") {
                field("Падение индекса за день, %", $model.config.thresholds.marketDayDropPct)
                levels("Коррекция / медвежий рынок, %", $model.config.thresholds.marketCorrectionLevels)
                field("VIX: паника от", $model.config.thresholds.vixPanic)
            }
            Section {
                Button("Показать папку с данными в Finder") { NSWorkspace.shared.open(model.dataFolder) }
                    .buttonStyle(.glass)
            } footer: {
                Text("Настройки и списки сохраняются автоматически.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .task {
            // SMAppService.mainApp.status трогаем только внутри настоящего бандла.
            if hasAppBundle { launchAtLogin = SMAppService.mainApp.status == .enabled }
        }
    }

    @MainActor
    private func testAI() async {
        aiTesting = true
        aiTestResult = nil
        defer { aiTesting = false }
        do {
            try await model.testAI()
            aiTestFailed = false
            aiTestResult = "Подключение работает"
        } catch {
            aiTestFailed = true
            aiTestResult = error.localizedDescription
        }
    }

    private func field(_ title: String, _ value: Binding<Double>) -> some View {
        TextField(title, value: value, format: .number)
            .multilineTextAlignment(.trailing)
    }

    private func columnBinding(_ column: PortfolioColumn) -> Binding<Bool> {
        Binding(
            get: { model.config.settings.portfolioColumns.contains(column) },
            set: { on in
                if on {
                    if !model.config.settings.portfolioColumns.contains(column) {
                        model.config.settings.portfolioColumns.append(column)
                    }
                } else {
                    model.config.settings.portfolioColumns.removeAll { $0 == column }
                }
            }
        )
    }

    private func levels(_ title: String, _ value: Binding<[Double]>) -> some View {
        TextField(title, text: Binding(
            get: { value.wrappedValue.map { Fmt.num($0, 0) }.joined(separator: ", ") },
            set: { text in
                let parsed = text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " })
                    .compactMap { Fmt.parse(String($0)) }
                if !parsed.isEmpty { value.wrappedValue = parsed.sorted() }
            }
        ))
        .multilineTextAlignment(.trailing)
    }
}
