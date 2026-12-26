import SwiftUI
import UniformTypeIdentifiers

/// Brings in recordings made elsewhere.
struct ImportMemoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isChoosing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text("Bring in a recipe you already recorded").type(.screenTitle).accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle("From Voice Memos")
                        step(1, "Open the recording in Voice Memos.")
                        step(2, "Tap the menu, then Share.")
                        step(3, "Choose Comalito.")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle("From Files")
                        Text("Any audio file works. The original isn’t changed.")
                            .type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                }
                .foregroundStyle(Color.ink)
                .padding(Space.margin)
            }
            .background(Color.ground)
            .safeAreaBar(edge: .bottom) {
                Button("Choose a file") { isChoosing = true }.buttonStyle(.primary).padding(.horizontal, Space.margin)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { model.importMemo(from: url) }
        }
        .presentsMessages()
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").type(.amount).frame(minWidth: 26, alignment: .leading)
            Text(text).type(.body)
        }
    }
}
