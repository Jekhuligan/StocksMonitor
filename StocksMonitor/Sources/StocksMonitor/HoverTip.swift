import SwiftUI

/// Всплывающая подсказка по наведению.
///
/// Системный `.help` в карточке не появлялся (стеклянные плитки внутри ScrollView),
/// поэтому показываем обычный popover: он рисуется поверх окна и не обрезается
/// прокруткой. Небольшая задержка гасит мелькание, пока курсор идёт по плиткам.
private struct HoverTipModifier: ViewModifier {
    let text: String
    @State private var show = false
    @State private var pending: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                pending?.cancel()
                if inside {
                    pending = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled else { return }
                        show = true
                    }
                } else {
                    show = false
                }
            }
            // Запасной путь: если наведение почему-то не сработало, плитку можно нажать.
            .onTapGesture { show.toggle() }
            .popover(isPresented: $show, arrowEdge: .bottom) {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .frame(width: 340, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
            }
    }
}

extension View {
    /// Подсказка при наведении: что это за параметр, как считается и на что влияет.
    func hoverTip(_ text: String) -> some View {
        modifier(HoverTipModifier(text: text))
    }
}
