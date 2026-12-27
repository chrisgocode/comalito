import SwiftUI

/// Solid capsule, 54 high. One per screen.
struct PrimaryButtonStyle: ButtonStyle {
    var fillsWidth = true
    var isDestructive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .type(.primaryButton)
            .foregroundStyle(isDestructive ? Color.ground : Color.onAction)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 54)
            .background(isDestructive ? Color.destructive : Color.action, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            // Lists pass behind it, and shouldn't show through while it is faded.
            .background(Color.ground, in: .capsule)
            .contentShape(.capsule)
    }
}

/// Grey capsule, 44 high.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .type(.button)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(Color.fill, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .contentShape(.capsule)
    }
}

/// On iron, 48 high. The light one is the main action there.
struct IronButtonStyle: ButtonStyle {
    var isMain = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .type(.button)
            .foregroundStyle(isMain ? Color.iron : Color.onIron)
            .padding(.horizontal, 22)
            .frame(minHeight: 48)
            .background(isMain ? Color.onIron : Color.ironControl, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: Self { PrimaryButtonStyle() }
    static var primaryCompact: Self { PrimaryButtonStyle(fillsWidth: false) }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondaryFill: Self { SecondaryButtonStyle() }
}

extension ButtonStyle where Self == IronButtonStyle {
    static var iron: Self { IronButtonStyle() }
    static var ironMain: Self { IronButtonStyle(isMain: true) }
}

/// Closes an editor, asking first when something would be lost.
struct DiscardButton: View {
    var hasEdits: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var isAsking = false

    var body: some View {
        Button("Close", systemImage: "xmark") { if hasEdits { isAsking = true } else { dismiss() } }
            .confirmationDialog("Discard your changes?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
            }
    }
}

extension View {
    /// Keeps changes until they are saved or discarded: from swiping the sheet away, and from what a notification or
    /// link would open over it.
    func protectsEdits(_ hasEdits: Bool) -> some View { modifier(EditProtection(hasEdits: hasEdits)) }
}

private struct EditProtection: ViewModifier {
    var hasEdits: Bool
    @Environment(AppModel.self) private var model
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(hasEdits)
            .onChange(of: hasEdits, initial: true) { if hasEdits { model.editsBegan(in: id) } }
            .onDisappear { model.editorClosed(id) }
    }
}

/// Save in a toolbar, solid so it stands out from Close.
struct SaveButton: View {
    var title: LocalizedStringKey = "Save"
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).foregroundStyle(isEnabled ? Color.onAction : Color.secondaryInk)
        }
        .buttonStyle(.glassProminent)
        .tint(isEnabled ? Color.action : Color.fill)
    }
}

/// A row in a list of choices, chosen one filled and ticked.
struct ChoiceRow: View {
    var title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var isChosen: Bool
    var choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 14) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isChosen ? Color.action : Color.secondaryInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.body)
                    if let detail { Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 54)
            .background(isChosen ? Color.fill : .clear, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// On a grey box, where a grey button would disappear.
struct BoxButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(.button).foregroundStyle(Color.ink)
            .padding(.horizontal, 18).frame(minHeight: 44)
            .background(Color.ground, in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == BoxButtonStyle {
    static var box: Self { BoxButtonStyle() }
}
