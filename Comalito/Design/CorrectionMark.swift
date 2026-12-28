import SwiftUI

/// The old value struck through and the new one on yellow. The app's one loud moment.
struct CorrectionMark: View {
    var old: String?
    var new: String?
    var size: CGFloat
    /// Draws itself: the bar crosses, then the patch wipes in.
    var animates = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isStruck = false
    @State private var isPatched = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.3) {
            if let old {
                Text(old)
                    .foregroundStyle(Color.secondaryInk)
                    .overlay { StrikeBar(size: size, text: old, progress: struck ? 1 : 0) }
            }
            if let new {
                Text(new)
                    .foregroundStyle(Color.onMasa)
                    .padding(.vertical, size * 0.03)
                    .padding(.horizontal, size * 0.22)
                    .background(Color.masa, in: .rect(cornerRadius: size * 0.16))
                    .mask(alignment: .leading) {
                        Rectangle().scaleEffect(x: patched ? 1 : 0, anchor: .leading)
                    }
            }
        }
        .font(.system(size: size, weight: .semibold).width(.expanded))
        .lineLimit(1)
        .fixedSize()
        .accessibilityHidden(true)
        .task {
            guard animates, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.18)) { isStruck = true }
            try? await Task.sleep(for: .milliseconds(180))
            withAnimation(.easeOut(duration: 0.22)) { isPatched = true }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: isPatched) { _, now in now }
    }

    private var struck: Bool { !animates || reduceMotion || isStruck }
    private var patched: Bool { !animates || reduceMotion || isPatched }
}

/// Falls left to right, because a rising bar hides the shape of 2, 4 and 7.
private struct StrikeBar: View {
    var size: CGFloat
    var text: String
    var progress: CGFloat

    var body: some View {
        GeometryReader { box in
            let angle = Angle.degrees(text.count > 3 ? 8 : 27)
            let length = box.size.width / cos(angle.radians) + size * 0.32
            Capsule()
                .fill(Color.ink)
                .stroke(Color.ground, lineWidth: size * 0.09)
                .overlay { Capsule().fill(Color.ink) }
                .frame(width: length * progress, height: size * 0.11)
                .frame(width: length, alignment: .leading)
                .rotationEffect(angle)
                .position(x: box.size.width / 2, y: box.size.height / 2)
        }
    }
}

/// A change in a list: the mark, what it is about, and when and why.
struct ChangeRow: View {
    var name: String
    var old: String?
    var new: String?
    var isStep = false
    var detail: String?
    var size: CGFloat = 28

    /// Long wording doesn't fit in a mark, so it reads as text instead.
    private var isWording: Bool { isStep || max(old?.count ?? 0, new?.count ?? 0) > 8 }

    var body: some View {
        Group {
            if isWording {
                VStack(alignment: .leading, spacing: 4) {
                    if let old { Text(old).strikethrough(color: .ink).foregroundStyle(Color.secondaryInk) }
                    if let new {
                        Text(new).foregroundStyle(Color.onMasa)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.masa, in: .rect(cornerRadius: 6))
                    }
                    if !name.isEmpty { Text(name) }
                    detailLine
                }
                .type(.body)
            } else if size > 40 {
                // The name goes beside the mark if it fits, and under it if not.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.gap) {
                        mark; label.lineLimit(1).fixedSize()
                    }
                    HStack(alignment: .center, spacing: Space.gap) {
                        mark; label.frame(minWidth: 110, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        mark; label
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Space.gap) {
                    mark.frame(minWidth: Space.amountColumn, alignment: .leading).fixedSize()
                    label
                }
            }
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var mark: some View { CorrectionMark(old: old, new: new, size: size) }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(nameAndState).type(size > 40 ? .dishName : .body)
            detailLine
        }
    }

    @ViewBuilder private var detailLine: some View {
        if let detail { Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk) }
    }

    private var nameAndState: String {
        if old == nil { return String(localized: "\(name), added") }
        if new == nil { return String(localized: "\(name), removed") }
        return name
    }

    private var spoken: String {
        let change =
            switch (old, new) {
            case (let old?, let new?): String(localized: "\(name), \(new), was \(old)")
            case (nil, let new?): String(localized: "\(name), \(new), added")
            default: String(localized: "\(name), removed")
            }
        return [change, detail].compactMap(\.self).joined(separator: ". ")
    }
}
