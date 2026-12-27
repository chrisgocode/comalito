import SwiftUI

/// An amount and a name on one baseline. A wide amount, or very large text, puts the amount above.
struct AmountRow: View {
    var amount: String
    var name: String
    /// What it was before, when it changed.
    var note: String?
    var isChanged = false
    /// Off when no ingredient in the list has an amount, so nothing sits in the first column.
    var hasColumn = true

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if !hasColumn {
                nameAndNote
            } else if typeSize.isAccessibilitySize || amount.count > 9 {
                VStack(alignment: .leading, spacing: 2) {
                    amountText; nameAndNote
                }
                .padding(.vertical, 8)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Space.gap) {
                    amountText.frame(width: Space.amountColumn, alignment: .leading)
                    nameAndNote
                }
                .padding(.vertical, 9)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([name, amount, note].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
    }

    @ViewBuilder private var amountText: some View {
        if isChanged, let split = amount.firstIndex(of: " ") {
            // Only the number changed, so only the number is marked.
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Patch(text: String(amount[..<split]))
                Text(amount[amount.index(after: split)...]).type(.amount)
            }
        } else if isChanged {
            Patch(text: amount)
        } else {
            Text(amount).type(.amount)
        }
    }

    private var nameAndNote: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).type(.body)
            if let note { Text(note).type(.supporting).foregroundStyle(Color.secondaryInk) }
        }
    }
}

/// An amount that changed.
struct Patch: View {
    var text: String

    var body: some View {
        Text(text).type(.amount)
            .foregroundStyle(Color.onMasa)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color.masa, in: .rect(cornerRadius: 3))
    }
}

/// Says what is going on and offers what to do about it.
struct StatusBox<Actions: View>: View {
    var icon: String
    var title: LocalizedStringKey
    var text: LocalizedStringKey
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).font(.body.weight(.medium))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.button)
                Text(text).type(.supporting).foregroundStyle(Color.secondaryInk)
                actions
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.ink)
        .padding(14)
        .background(Color.fill, in: .rect(cornerRadius: 14))
    }
}

extension StatusBox where Actions == EmptyView {
    init(icon: String, title: LocalizedStringKey, text: LocalizedStringKey) {
        self.init(icon: icon, title: title, text: text) { EmptyView() }
    }
}

/// A labelled row in a form: name on the left, value on the right.
struct FormRow<Value: View>: View {
    var title: LocalizedStringKey
    @ViewBuilder var value: Value

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).type(.body).foregroundStyle(Color.secondaryInk)
                Spacer(minLength: 8)
                value.type(.body)
            }
            .frame(minHeight: 48)
            Rectangle().fill(Color.line).frame(height: 0.5)
        }
        .foregroundStyle(Color.ink)
    }
}

struct SectionTitle: View {
    var title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title).type(.section).foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A heading, a sentence, and whatever helps next. For empty screens and problems.
struct Message<Content: View>: View {
    var title: LocalizedStringKey
    var text: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Beside something flexible, the layout would rather cut the words short.
            Text(title).type(.screenTitle).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(text).type(.supporting).foregroundStyle(Color.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            content
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something to switch on or off, with what it means underneath.
struct SwitchRow: View {
    var title: LocalizedStringKey
    var detail: LocalizedStringKey?
    @Binding var isOn: Bool

    var body: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.body)
                    if let detail { Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .tint(Color.switchOn)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            Rectangle().fill(Color.line).frame(height: 0.5)
        }
        .foregroundStyle(Color.ink)
    }
}

/// One thing about to happen: an icon, a heading and a sentence.
struct PointRow: View {
    var icon: String
    var title: LocalizedStringKey
    var text: LocalizedStringKey

    @ScaledMetric(relativeTo: .title3) private var iconWidth = 30.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon).font(.title3).frame(width: iconWidth).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.button)
                Text(text).type(.supporting).foregroundStyle(Color.secondaryInk)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A line in a list of what somebody sees or keeps.
struct FactRow: View {
    var icon: String
    var text: LocalizedStringKey

    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 22.0

    init(_ icon: String, _ text: LocalizedStringKey) {
        self.icon = icon
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(Color.secondaryInk).frame(width: iconWidth)
                .accessibilityHidden(true)
            Text(text).type(.body)
        }
    }
}
