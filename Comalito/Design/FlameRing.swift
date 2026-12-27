import SwiftUI

/// Gas jets around the iron. They burn only when something is live.
struct FlameRing: View {
    enum Heat: Equatable {
        case off
        /// While a recipe is being written. Burns quietly by itself.
        case low
        /// How loud the voice is, 0 to 1.
        case voice(Double)
        /// How much of a timer is left, 0 to 1.
        case timer(Double)
    }

    var heat: Heat
    /// The iron's radius. Jets stand on its edge.
    var radius: CGFloat
    /// The part of the circle that has jets, in degrees either side of the top.
    var spread: Double = 180
    var jets = 60

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !flickers)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, time: flickers ? timeline.date.timeIntervalSinceReferenceDate : 0)
            }
        }
        .accessibilityHidden(true)
    }

    /// A timer stays still, so it can be read. It changes once a second.
    private var flickers: Bool {
        switch heat {
        case .voice, .low: !reduceMotion
        case .off, .timer: false
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let isWhole = spread >= 180
        for index in 0..<jets {
            // Clockwise from the top for a whole ring; from left to right for an arc.
            let degrees =
                isWhole
                ? Double(index) / Double(jets) * 360 : -spread + (Double(index) + 0.5) / Double(jets) * spread * 2
            let height = height(index, degrees: degrees, time: time)
            var jet = context
            jet.translateBy(x: centre.x, y: centre.y)
            jet.rotate(by: .degrees(degrees))
            jet.translateBy(x: 0, y: -radius)
            if height == 0 {
                jet.fill(Path(ellipseIn: CGRect(x: -1.5, y: -9, width: 3, height: 3)), with: .color(.port))
                continue
            }
            var lean = sin(Double(index) * 2.4) * 2.5
            // A draught moves along the ring.
            if heat == .low { lean += 3.5 * sin(time * 2.1 - Double(index) * 0.45) }
            let width = isWhole ? 9.0 : 8 + height * 0.1
            jet.fill(Self.tongue(width: width, height: height, lean: lean), with: .color(.flame))
            jet.fill(
                Self.tongue(width: width * 0.48, height: height * 0.56, lean: lean * 0.5),
                with: .color(.flameCore)
            )
        }
    }

    private func height(_ index: Int, degrees: Double, time: TimeInterval) -> Double {
        switch heat {
        case .off: return 0
        case .low:
            let seed = Double(index) * 12.9898
            if !flickers { return 24 + 4 * sin(Double(index) * 1.7) }
            let slow = sin(time * 1.7 + seed) * sin(time * 2.9 + seed * 1.7)
            return 25 + 9 * slow + 4 * sin(time * 7.3 + seed * 2.3)
        case .timer(let left):
            // They go out clockwise from the top.
            return Double(index) / Double(jets) >= 1 - left ? 17 : 0
        case .voice(let level):
            if reduceMotion { return level > 0.55 ? 52 : level > 0.2 ? 36 : 22 }
            let profile = cos(degrees / spread * .pi / 2)
            let seed = Double(index) * 12.9898
            let flicker = 0.62 + 0.38 * sin(time * 9 + seed) * sin(time * 5.3 + seed * 1.7)
            return 18 + 6 * sin(time * 6 + seed) + (14 + 40 * profile) * level * flicker
        }
    }

    /// A flat tongue of flame. Its foot is below zero, where the iron covers it.
    private static func tongue(width: Double, height: Double, lean: Double) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -width / 2, y: 4))
        path.addCurve(
            to: CGPoint(x: lean, y: -height),
            control1: CGPoint(x: -width * 0.95, y: -height * 0.32),
            control2: CGPoint(x: -width * 0.18 + lean, y: -height * 0.62)
        )
        path.addCurve(
            to: CGPoint(x: width / 2, y: 4),
            control1: CGPoint(x: width * 0.18 + lean, y: -height * 0.62),
            control2: CGPoint(x: width * 0.95, y: -height * 0.32)
        )
        path.closeSubpath()
        return path
    }
}

/// A comal on a low flame, as small as an icon. Something is being written.
struct SmallBurner: View {
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            FlameRing(heat: .low, radius: 34, jets: 16).frame(width: 140, height: 140)
            Iron(diameter: 68)
        }
        .scaleEffect(size / 140)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
