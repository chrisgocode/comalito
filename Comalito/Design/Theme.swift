import SwiftUI
import UIKit

/// Colours from docs/design.md. Yellow means changed and blue means live. Nothing else uses them.
extension Color {
    static let ground = Color(light: 0xF3F5F2, dark: 0x2B2C2A)
    static let ink = Color(light: 0x151817, dark: 0xF2F4F0)
    /// Supporting text. Becomes `ink` with Increase Contrast.
    static let secondaryInk = Color(
        light: 0x535C59,
        dark: 0xB7BDB6,
        highContrastLight: 0x151817,
        highContrastDark: 0xF2F4F0
    )
    static let fill = Color(light: 0xE4E6E3, dark: 0x434542)
    static let line = Color(light: 0xD0D5CF, dark: 0x4A4D49)

    static let iron = Color(light: 0x17191B, dark: 0x0E0F0F)
    static let lip = Color(light: 0x4A5255, dark: 0x676C67)
    static let onIron = Color(light: 0xF0F3F1, dark: 0xF0F3F1)
    static let ironControl = Color(light: 0x33393C, dark: 0x33393C)

    static let action = Color(light: 0x17191B, dark: 0xF2F4F0)
    static let onAction = Color(light: 0xFFFFFF, dark: 0x17191B)

    /// Changed, and only that.
    static let masa = Color(light: 0xF0C853, dark: 0xF0C853)
    static let onMasa = Color(light: 0x191500, dark: 0x191500)

    static let herb = Color(light: 0x2B6530, dark: 0x9CCB86)
    static let destructive = Color(light: 0xA8261B, dark: 0xFF9C8C)

    /// Live, and only that.
    static let live = Color(light: 0x1650CC, dark: 0x94BFFF)
    static let flame = Color(light: 0x1F5FE8, dark: 0x3B7BFF)
    static let flameCore = Color(light: 0xA6D0FF, dark: 0xC9E4FF)
    static let port = Color(light: 0x929B98, dark: 0x737873)

    static let enamel = Color(light: 0xEEF1EF, dark: 0xEEF1EF)
    static let enamelWell = Color(light: 0xC3CBC8, dark: 0xC3CBC8)
    static let onEnamel = Color(light: 0x151817, dark: 0x151817)

    private init(light: UInt32, dark: UInt32, highContrastLight: UInt32? = nil, highContrastDark: UInt32? = nil) {
        self.init(
            uiColor: UIColor { traits in
                let isDark = traits.userInterfaceStyle == .dark
                let isHigh = traits.accessibilityContrast == .high
                let value =
                    isDark ? (isHigh ? highContrastDark ?? dark : dark) : (isHigh ? highContrastLight ?? light : light)
                return UIColor(
                    red: CGFloat(value >> 16 & 0xFF) / 255,
                    green: CGFloat(value >> 8 & 0xFF) / 255,
                    blue: CGFloat(value & 0xFF) / 255,
                    alpha: 1
                )
            }
        )
    }
}

/// Text styles from docs/design.md. Each scales with the system style it stands in for.
struct TypeRole {
    var size: CGFloat
    var style: Font.TextStyle
    var weight = Font.Weight.regular
    var width = Font.Width.standard
    var tracking: CGFloat = 0
    var spacing: CGFloat = 0

    private static func expanded(_ size: CGFloat, _ style: Font.TextStyle, tracking: CGFloat = 0, spacing: CGFloat = 0)
        -> TypeRole
    {
        TypeRole(size: size, style: style, weight: .semibold, width: .expanded, tracking: tracking, spacing: spacing)
    }

    static let mealDate = expanded(58, .largeTitle)
    static let timer = expanded(56, .largeTitle)
    static let recordingTime = expanded(54, .largeTitle)
    static let recipeName = expanded(46, .largeTitle, tracking: -1.6, spacing: -5)
    static let cookStep = TypeRole(size: 44, style: .largeTitle, weight: .semibold, tracking: -1, spacing: -3)
    static let profileName = expanded(36, .largeTitle)
    static let screenTitle = expanded(31, .largeTitle)
    static let cookIngredient = TypeRole(size: 27, style: .title)
    static let cookAmount = expanded(24, .title)
    static let transcript = TypeRole(size: 25, style: .title2, spacing: 3)
    static let draftName = expanded(24, .title2)
    static let dishName = expanded(20, .title3)
    static let section = TypeRole(size: 21, style: .title3, weight: .semibold)
    static let writing = TypeRole(size: 19, style: .body)
    static let writingAmount = expanded(18, .body)
    static let primaryButton = TypeRole(size: 18, style: .body, weight: .semibold)
    static let button = TypeRole(size: 17, style: .body, weight: .semibold)
    static let body = TypeRole(size: 17, style: .body)
    static let amount = expanded(16, .body)
    static let supporting = TypeRole(size: 15, style: .subheadline)
    static let plateLabel = expanded(13, .caption)
}

extension View {
    func type(_ role: TypeRole) -> some View { modifier(TypeModifier(role: role)) }
}

private struct TypeModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let role: TypeRole

    init(role: TypeRole) {
        self.role = role
        _size = ScaledMetric(wrappedValue: role.size, relativeTo: role.style)
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: role.weight).width(role.width))
            .tracking(role.tracking)
            .lineSpacing(role.spacing)
    }
}

enum Space {
    static let margin: CGFloat = 20
    static let amountColumn: CGFloat = 96
    static let gap: CGFloat = 14
}

extension String {
    /// Keeps small Spanish words with the word after them: "Salsa verde / de molcajete".
    var keepingSmallWords: String {
        replacing(#/\b(de|del|con|la|las|los|el|y|a|al)\s/#.ignoresCase()) { "\($0.1)\u{00A0}" }
    }
}
