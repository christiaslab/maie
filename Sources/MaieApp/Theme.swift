import SwiftUI

struct MaieTheme {
    let scheme: ColorScheme

    var ink: Color { Color(nsColor: .labelColor) }
    var muted: Color { Color(nsColor: .secondaryLabelColor) }
    var accent: Color {
        scheme == .dark
            ? Color(red: 0.66, green: 0.78, blue: 0.69)
            : Color(red: 0.28, green: 0.39, blue: 0.32)
    }
    var paper: Color {
        scheme == .dark
            ? Color(red: 0.12, green: 0.13, blue: 0.125)
            : Color(red: 0.975, green: 0.969, blue: 0.95)
    }
    var surface: Color { ink.opacity(scheme == .dark ? 0.045 : 0.032) }
    var line: Color { ink.opacity(0.09) }
}

/// One type scale for the app. Adjust readability here, not at call sites.
enum MaieType {
    static let caption: CGFloat = 11
    static let small: CGFloat = 12
    static let text: CGFloat = 13
    static let body: CGFloat = 14
}

let maieReadingWidth: CGFloat = 560
let maieCompactHeight: CGFloat = 640

extension View {
    func readingColumn() -> some View {
        frame(maxWidth: maieReadingWidth, alignment: .leading)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
    }
}

private struct ShowsQuietActionsKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while a message is not under the pointer, so its secondary actions stay out of the way.
    var showsQuietActions: Bool {
        get { self[ShowsQuietActionsKey.self] }
        set { self[ShowsQuietActionsKey.self] = newValue }
    }
}

final class HoverState: ObservableObject {
    @Published var isHovering = false
}

/// Reveals `QuietAction` content inside this view only while the pointer is over it.
struct RevealsQuietActionsOnHover: ViewModifier {
    @StateObject private var hover = HoverState()

    func body(content: Content) -> some View {
        content
            .environment(\.showsQuietActions, hover.isHovering)
            .onHover { hover.isHovering = $0 }
    }
}

/// A secondary action that is visible only while its message is hovered.
/// It keeps its space so the layout does not jump.
struct QuietAction<Content: View>: View {
    @Environment(\.showsQuietActions) private var shown
    private let always: Bool
    private let content: Content

    init(always: Bool = false, @ViewBuilder content: () -> Content) {
        self.always = always
        self.content = content()
    }

    var body: some View {
        let visible = always || shown
        content.opacity(visible ? 1 : 0).allowsHitTesting(visible)
    }
}
