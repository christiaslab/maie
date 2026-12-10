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

let maieReadingWidth: CGFloat = 560
let maieCompactHeight: CGFloat = 640

extension View {
    func readingColumn() -> some View {
        frame(maxWidth: maieReadingWidth, alignment: .leading)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
    }
}
