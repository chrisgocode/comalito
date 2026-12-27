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
    /// The gap between two posts on the home page, so it is plain where one ends.
    static let band = Color(light: 0xD6DDD8, dark: 0x1B1C1A)

    static let iron = Color(light: 0x17191B, dark: 0x0E0F0F)
    static let lip = Color(light: 0x4A5255, dark: 0x676C67)
    static let onIron = Color(light: 0xF0F3F1, dark: 0xF0F3F1)
    static let ironControl = Color(light: 0x33393C, dark: 0x33393C)

    static let action = Color(light: 0x17191B, dark: 0xF2F4F0)
    static let onAction = Color(light: 0xFFFFFF, dark: 0x17191B)

    /// A switch that is on. Its knob is always white, so this stays darker than `action` in the dark.
    static let switchOn = Color(light: 0x17191B, dark: 0x7F8680)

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

    /// The system may ask for a colour on any thread, so none of this belongs to the main actor.
    private nonisolated init(
        light: UInt32,
        dark: UInt32,
        highContrastLight: UInt32? = nil,
        highContrastDark: UInt32? = nil
    ) {
        self.init(
            uiColor: UIColor { @Sendable traits in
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
    /// Line height as a share of the size. The large sizes sit tighter than the system does.
    var lineHeight: CGFloat?

    private static func expanded(
        _ size: CGFloat,
        _ style: Font.TextStyle,
        tracking: CGFloat = 0,
        lineHeight: CGFloat? = nil
    ) -> TypeRole {
        TypeRole(
            size: size,
            style: style,
            weight: .semibold,
            width: .expanded,
            tracking: tracking,
            lineHeight: lineHeight
        )
    }

    static let mealDate = expanded(58, .largeTitle)
    static let timer = expanded(56, .largeTitle)
    static let recordingTime = expanded(54, .largeTitle)
    static let recipeName = expanded(46, .largeTitle, tracking: -1.6, lineHeight: 1.04)
    static let cookStep = TypeRole(size: 44, style: .largeTitle, weight: .semibold, tracking: -1, lineHeight: 1.09)
    static let longCookStep = TypeRole(
        size: 35,
        style: .largeTitle,
        weight: .semibold,
        tracking: -0.7,
        lineHeight: 1.12
    )
    static let veryLongCookStep = TypeRole(size: 28, style: .title, weight: .semibold, tracking: -0.4, lineHeight: 1.16)
    static let profileName = expanded(36, .largeTitle, lineHeight: 1.12)
    static let screenTitle = expanded(31, .largeTitle, lineHeight: 1.16)
    static let cookIngredient = TypeRole(size: 27, style: .title)
    static let cookAmount = expanded(24, .title)
    static let transcript = TypeRole(size: 25, style: .title2, lineHeight: 1.32)
    static let draftName = expanded(24, .title2)
    static let postName = expanded(26, .title2, lineHeight: 1.19)
    static let dishName = expanded(20, .title3)
    static let section = TypeRole(size: 21, style: .title3, weight: .semibold)
    static let writing = TypeRole(size: 19, style: .body)
    static let writingAmount = expanded(18, .body)
    static let primaryButton = TypeRole(size: 18, style: .body, weight: .semibold)
    static let button = TypeRole(size: 17, style: .body, weight: .semibold)
    static let body = TypeRole(size: 17, style: .body)
    /// What people say to each other. More air between lines than a recipe needs.
    static let reading = TypeRole(size: 17, style: .body, lineHeight: 1.41)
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

    @ViewBuilder func body(content: Content) -> some View {
        let text = content.font(.system(size: size, weight: role.weight).width(role.width)).tracking(role.tracking)
        if let lineHeight = role.lineHeight {
            text.lineHeight(.multiple(factor: lineHeight)).textRenderer(Unclipped())
        } else {
            text
        }
    }
}

/// Lines set tighter than the font's own height would lose the tails of p, g and y.
private nonisolated struct Unclipped: TextRenderer {
    var displayPadding: EdgeInsets { EdgeInsets(top: 12, leading: 4, bottom: 16, trailing: 4) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
    }
}

enum Space {
    static let margin: CGFloat = 20
    static let amountColumn: CGFloat = 96
    static let gap: CGFloat = 14
}

extension String {
    /// Keeps a number with what it counts: "20 minutes".
    var keepingAmounts: String { replacing(#/(\d)\s/#) { "\($0.1)\u{00A0}" } }

    /// Keeps small Spanish words with the word after them: "Salsa verde / de molcajete".
    fileprivate var keepingSmallWords: String {
        replacing(#/\b(de|del|con|la|las|los|el|y|a|al)\s/#.ignoresCase()) { "\($0.1)\u{00A0}" }
    }
}

extension Text {
    /// A dish's name, broken well across lines and still read and found as it was written.
    init(dish name: String) { self = Text(name.keepingSmallWords).accessibilityLabel(name) }

    /// Someone's own words, in which web addresses can be opened.
    init(linked words: String) {
        var text = AttributedString(words)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: words, range: NSRange(words.startIndex..., in: words)) ?? [] {
            guard let range = Range(match.range, in: text) else { continue }
            text[range].link = match.url
            text[range].underlineStyle = .single
        }
        self.init(text)
    }

    /// A field's example text. The system's own is too faint to read in a kitchen.
    static func hint(_ text: LocalizedStringKey) -> Text { Text(text).foregroundStyle(Color.secondaryInk) }
}
