import SwiftUI

/// Semantic opacity scale matching Animeko's `Colors.kt`.
public enum AniAlpha {
    public static let looming: Double = 0.9
    public static let slightlyWeaken: Double = 0.618
    public static let weaken: Double = 0.5
    public static let stronglyWeaken: Double = 0.382
    public static let disabledWeaken: Double = 0.12
}

/// Curated 11 seed color options matching Animeko's theme palette.
public enum AniThemePalette {
    public static let defaultSeedARGB: UInt32 = 0xFF4F5BD5

    public static let seedColorOptionsARGB: [UInt32] = [
        0xFF3E7B52,
        0xFF287D7B,
        0xFF267196,
        0xFF39619E,
        0xFF5A53A1,
        defaultSeedARGB,
        0xFF7D4B9E,
        0xFF9C4688,
        0xFFA8475C,
        0xFF9E5B33,
        0xFF7D6E2E,
    ]
}

public extension Color {
    /// Creates a SwiftUI `Color` from a 32-bit `0xAARRGGBB` integer.
    init(argb: UInt32) {
        let a = Double((argb >> 24) & 0xFF) / 255.0
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// Parses CSS-like hex (`#RGB`, `#RRGGBB`, `#AARRGGBB`) or basic named colors used in Bangumi BBCode.
    init?(cssColor raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("#") {
            let hex = String(value.dropFirst())
            switch hex.count {
            case 3:
                guard let v = UInt32(hex, radix: 16) else { return nil }
                let r = ((v >> 8) & 0xF) * 17
                let g = ((v >> 4) & 0xF) * 17
                let b = (v & 0xF) * 17
                self.init(argb: 0xFF000000 | (r << 16) | (g << 8) | b)
                return
            case 6:
                guard let v = UInt32(hex, radix: 16) else { return nil }
                self.init(argb: 0xFF000000 | v)
                return
            case 8:
                guard let v = UInt32(hex, radix: 16) else { return nil }
                self.init(argb: v)
                return
            default:
                return nil
            }
        }

        switch value {
        case "red": self = .red
        case "blue": self = .blue
        case "green": self = .green
        case "orange": self = .orange
        case "yellow": self = .yellow
        case "purple": self = .purple
        case "pink": self = .pink
        case "gray", "grey": self = .gray
        case "black": self = .black
        case "white": self = .white
        case "cyan": self = .cyan
        case "teal": self = .teal
        case "indigo": self = .indigo
        case "brown": self = .brown
        default: return nil
        }
    }
}

private struct AniUseBlackBackgroundKey: EnvironmentKey {
    static let defaultValue = false
}

private struct AniFrostedGlassKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    var aniUseBlackBackground: Bool {
        get { self[AniUseBlackBackgroundKey.self] }
        set { self[AniUseBlackBackgroundKey.self] = newValue }
    }

    var aniFrostedGlassEnabled: Bool {
        get { self[AniFrostedGlassKey.self] }
        set { self[AniFrostedGlassKey.self] = newValue }
    }
}

/// Applies OLED pure-black background when dark mode and `aniUseBlackBackground` are active.
public struct AniAdaptiveBackgroundModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.aniUseBlackBackground) private var useBlackBackground

    public init() {}

    public func body(content: Content) -> some View {
        if colorScheme == .dark && useBlackBackground {
            content.background(Color.black.ignoresSafeArea())
        } else {
            content
        }
    }
}

public extension View {
    func aniAdaptiveBackground() -> some View {
        modifier(AniAdaptiveBackgroundModifier())
    }
}
