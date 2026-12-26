import AniCore
import Nuke
import SwiftUI

/// Application color scheme preference.
public enum AniColorSchemePreference: String, CaseIterable, Codable, Sendable {
    case automatic
    case light
    case dark

    public var colorScheme: ColorScheme? {
        switch self {
        case .automatic: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Shared design tokens for Animeko SwiftUI views.
public enum AniDesignTokens {
    public static let maxWideContentWidth: CGFloat = 1300
    public static let cardCornerRadius: CGFloat = 14
    public static let defaultImagePipeline = ImagePipeline.shared
}
