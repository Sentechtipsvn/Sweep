import SwiftUI
import UIKit

enum ForestTheme {
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.66, green: 0.90, blue: 0.73, alpha: 1)
            : UIColor(red: 0.08, green: 0.35, blue: 0.23, alpha: 1)
    })
    static let hero = LinearGradient(colors: [Color(red: 0.06, green: 0.27, blue: 0.18),
                                              Color(red: 0.12, green: 0.44, blue: 0.30)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct ForestBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(colors: scheme == .dark
            ? [Color(red: 0.06, green: 0.12, blue: 0.10), Color(red: 0.10, green: 0.17, blue: 0.14)]
            : [Color(red: 0.89, green: 0.94, blue: 0.89), Color(red: 0.97, green: 0.98, blue: 0.96)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

private struct ForestCardStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(opaque ? AnyShapeStyle(Color(uiColor: .secondarySystemBackground)) : AnyShapeStyle(.regularMaterial))
                .overlay {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .strokeBorder(ForestTheme.accent.opacity(scheme == .dark ? 0.24 : 0.12), lineWidth: 1)
                }
        }
    }
}

extension View {
    func forestCard() -> some View { modifier(ForestCardStyle()) }
}
