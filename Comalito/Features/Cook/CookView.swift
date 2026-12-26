import ComalitoKit
import SwiftUI
import UIKit

/// One step at a time, readable from across the kitchen.
struct CookView: View {
    @Environment(AppModel.self) private var model
    @Environment(CookTimers.self) private var timers
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Changes when another recipe's timer is tapped.
    @State private var cooking: AppModel.Cooking
    @State private var step: Int
    @State private var isShowingAll = false
    @State private var isAddingMeal = false

    init(cooking: AppModel.Cooking) {
        _cooking = State(initialValue: cooking)
        _step = State(initialValue: cooking.step ?? 0)
    }

    var body: some View {
        NavigationStack {
            if let recipe = model.library.recipe(cooking.recipeID) {
                screen(recipe, content: recipe.content)
            }
        }
        .presentsMessages()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func screen(_ recipe: RecipeRecord, content: RecipeContent) -> some View {
        let count = max(1, content.steps.count)
        let current = content.steps.indices.contains(step) ? content.steps[step] : nil
        let timer = timers.timer(recipe: recipe.id, step: step)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let current {
                    Text(current.text.keepingAmounts).type(stepSize(current.text))
                    ingredients(StepReader.ingredients(for: current, in: content), content)
                    if let minutes = current.minutes {
                        dial(recipe, minutes: minutes, timer: timer).padding(.top, 18)
                    }
                } else {
                    ingredients(content.ingredients, content)
                }
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.margin)
            .padding(.vertical, 12)
            .id("\(recipe.id) \(step)")
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom) { controls(recipe, count: count, timer: timer) }
        .background(Color.ground)
        .navigationTitle("Step \(step + 1) of \(count)")
        .navigationSubtitle(scaledServings(content).map { Text("Serves \($0)") } ?? Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                Button("All steps", systemImage: "list.bullet") { isShowingAll = true }
            }
        }
        .sheet(isPresented: $isShowingAll) { AllStepsView(content: content, servings: cooking.servings, step: $step) }
        .sheet(isPresented: $isAddingMeal, onDismiss: { dismiss() }) { MealEditor(meal: nil, recipe: recipe) }
    }

    /// Said only when the amounts differ from the written ones.
    private func scaledServings(_ content: RecipeContent) -> Int? {
        cooking.servings.flatMap { $0 == content.servings ? nil : $0 }
    }

    /// Long steps are set smaller, so the timer still fits below them.
    private func stepSize(_ text: String) -> TypeRole {
        text.count <= 75 ? .cookStep : text.count <= 140 ? .longCookStep : .veryLongCookStep
    }

    private func ingredients(_ lines: [Ingredient], _ content: RecipeContent) -> some View {
        let factor = Double(cooking.servings ?? content.servings ?? 1) / Double(content.servings ?? 1)
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { line in
                let name = line.name.split(separator: ",").first.map(String.init) ?? line.name
                let amount = Amount.display(line.amount, scaledBy: factor)
                Text("\(Text(amount).fontWeight(.semibold).fontWidth(.expanded))\(amount.isEmpty ? "" : " ")\(name)")
                    .type(.cookIngredient)
            }
        }
    }

    // MARK: - Timer

    @ViewBuilder private func dial(_ recipe: RecipeRecord, minutes: Int, timer: CookTimer?) -> some View {
        let start = {
            timers.start(recipe, step: step, servings: cooking.servings, length: Double(minutes) * 60)
        }
        if typeSize.isAccessibilitySize {
            HStack {
                Group {
                    if let timer { TimerText(timer: timer) } else { Text((Double(minutes) * 60).clock) }
                }
                .type(.draftName)
                Spacer()
                dialButton(timer, start: start).buttonStyle(.secondaryFill)
            }
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Dial(length: Double(minutes) * 60, timer: timer, now: timeline.date) { dialButton(timer, start: start) }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func dialButton(_ timer: CookTimer?, start: @escaping () -> Void) -> some View {
        if let timer, timer.isPaused {
            HStack(spacing: 6) {
                Button("Stop", systemImage: "xmark") { timers.stop(timer) }.labelStyle(.iconOnly)
                Button("Go on", systemImage: "play.fill") { timers.resume(timer) }
            }
        } else if let timer {
            Button("Pause", systemImage: "pause.fill") { timers.pause(timer) }
        } else {
            Button("Start", systemImage: "play.fill", action: start)
        }
    }

    // MARK: - Controls

    private func controls(_ recipe: RecipeRecord, count: Int, timer: CookTimer?) -> some View {
        VStack(spacing: 10) {
            // Soonest at the bottom, nearest the hand.
            ForEach(timers.timers.filter { $0.id != timer?.id }.sorted { $0.left(at: .now) > $1.left(at: .now) }) {
                other in
                TimerBar(timer: other, showsRecipe: other.recipeID != recipe.id) {
                    if other.recipeID != recipe.id {
                        cooking = .init(recipeID: other.recipeID, servings: other.servings)
                    }
                    step = other.step
                }
            }
            if timers.canOnlyRingHere, !timers.timers.isEmpty {
                Text("Alarms are off for Comalito, so keep it open to hear the timer.")
                    .type(.supporting).foregroundStyle(Color.secondaryInk)
            }
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                if let timer, timer.hasFinished(at: timeline.date) {
                    HStack(spacing: 10) {
                        Button("1 more minute") { timers.addMinute(timer) }.buttonStyle(
                            FinishedButtonStyle(isMain: false)
                        )
                        Button("Stop") { timers.stop(timer) }.buttonStyle(FinishedButtonStyle(isMain: true))
                    }
                } else {
                    steps(count: count)
                }
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.bottom, 4)
    }

    private func steps(count: Int) -> some View {
        HStack(spacing: 10) {
            if step > 0 {
                Button {
                    step -= 1
                } label: {
                    Image(systemName: "chevron.backward").font(.title3.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .frame(width: 54, height: 54)
                        .background(Color.fill, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous step")
            }
            Button(step + 1 < count ? "Next step" : "Finish") {
                if step + 1 < count { step += 1 } else { isAddingMeal = true }
            }
            .buttonStyle(.primary)
        }
    }
}

private struct FinishedButtonStyle: ButtonStyle {
    var isMain: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(.primaryButton)
            .foregroundStyle(isMain ? Color.onAction : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(isMain ? Color.action : Color.fill, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The comal as a timer. Its jets go out as the time does; when it is done the iron turns white.
private struct Dial<Controls: View>: View {
    var length: TimeInterval
    var timer: CookTimer?
    var now: Date
    @ViewBuilder var controls: Controls

    private let radius: CGFloat = 120

    var body: some View {
        let left = timer?.left(at: now) ?? length
        let isDone = timer != nil && left <= 0
        ZStack {
            if !isDone {
                FlameRing(heat: heat(left), radius: radius).frame(width: radius * 2 + 50, height: radius * 2 + 50)
            }
            Circle()
                .fill(isDone ? Color.white : Color.iron)
                .strokeBorder(isDone ? Color(white: 0.09) : Color.lip, lineWidth: isDone ? 6 : 5)
                .frame(width: radius * 2, height: radius * 2)
            if isDone {
                VStack(spacing: 2) {
                    Text("Done").font(.system(size: 50, weight: .semibold).width(.expanded))
                    Text("\((-left).clock) ago").type(.body).monospacedDigit()
                }
                .foregroundStyle(Color.onEnamel)
            } else {
                VStack(spacing: 8) {
                    Text(left.rounded(.up).clock)
                        .font(.system(size: left >= 3600 ? 40 : 54, weight: .semibold).width(.expanded))
                        .monospacedDigit()
                        .foregroundStyle(Color.onIron)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    controls.buttonStyle(.iron)
                }
                .padding(.horizontal, 18)
                .frame(width: radius * 2)
                .offset(y: 8)
            }
        }
        .frame(height: radius * 2 + 34)
        .animation(.easeInOut(duration: 0.3), value: isDone)
        .sensoryFeedback(.warning, trigger: isDone) { _, now in now }
        .accessibilityElement(children: .contain)
    }

    private func heat(_ left: TimeInterval) -> FlameRing.Heat {
        guard let timer, !timer.isPaused else { return .off }
        return .timer(left / max(1, timer.length))
    }
}

/// A timer from another step, or another recipe.
private struct TimerBar: View {
    var timer: CookTimer
    var showsRecipe: Bool
    var open: () -> Void

    @Environment(CookTimers.self) private var timers

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            HStack(spacing: 0) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        Circle()
                            .trim(from: 1 - max(0, timer.left(at: timeline.date) / max(1, timer.length)), to: 1)
                            .stroke(
                                timer.isPaused ? Color.onIron : Color(red: 0.54, green: 0.71, blue: 1),
                                style: .init(lineWidth: 5)
                            )
                            .rotationEffect(.degrees(-90))
                            .background { Circle().stroke(Color.ironControl, lineWidth: 5) }
                            .overlay {
                                if timer.isPaused {
                                    Image(systemName: "pause.fill").font(.system(size: 10))
                                        .accessibilityLabel("Paused")
                                }
                            }
                            .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 0) {
                            if showsRecipe { Text(timer.title).type(.body) }
                            Text("Step \(timer.step + 1)").type(showsRecipe ? .supporting : .body)
                        }
                        .lineLimit(1)
                        Spacer()
                        TimerText(timer: timer).font(.system(size: 22, weight: .semibold).width(.expanded))
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, timer.hasFinished(at: timeline.date) ? 4 : 16)
                    .frame(minHeight: 60)
                    .contentShape(.rect)
                }
                if timer.hasFinished(at: timeline.date) {
                    Button("Stop") { timers.stop(timer) }
                        .type(.button).padding(.leading, 10).padding(.trailing, 20)
                        .frame(minHeight: 60)
                        .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color.onIron)
        .background(Color.iron, in: .capsule)
    }
}

private struct AllStepsView: View {
    var content: RecipeContent
    var servings: Int?
    @Binding var step: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    let factor = Double(servings ?? content.servings ?? 1) / Double(content.servings ?? 1)
                    SectionTitle("Ingredients")
                    if let shown = servings ?? content.servings {
                        Text("Serves \(shown)").type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                    ForEach(content.ingredients) {
                        AmountRow(amount: Amount.display($0.amount, scaledBy: factor), name: $0.name)
                    }
                    SectionTitle("Steps").padding(.top, 20)
                    ForEach(Array(content.steps.enumerated()), id: \.element.id) { index, item in
                        Button {
                            step = index
                            dismiss()
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("\(index + 1)").type(.amount).frame(minWidth: 26, alignment: .leading)
                                Text(item.text).type(.body).fontWeight(index == step ? .semibold : .regular)
                                    .multilineTextAlignment(.leading)
                            }
                            .foregroundStyle(Color.ink)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(Color.ink)
                .padding(Space.margin)
            }
            .background(Color.ground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
    }
}
