import SwiftUI

/// Semantic color tokens. Views use these, never raw `Color` values, so a
/// rebrand or dark-mode tweak happens in one file.
public enum WeeveColor {
    public static let recording = Color.red
    public static let accent = Color.indigo
    /// Badge tint for recordings made on a Mac, distinct from the accent
    /// used for mobile-device recordings.
    public static let macAccent = Color.teal
    public static let secondaryLabel = Color.secondary
}

/// Semantic typography tokens.
public enum WeeveTypography {
    public static let transcriptBody = Font.body.leading(.loose)
    public static let timestamp = Font.caption.monospacedDigit()
    public static let sectionTitle = Font.headline
}

public enum WeeveSpacing {
    public static let small: CGFloat = 8
    public static let medium: CGFloat = 16
    public static let large: CGFloat = 24
}
