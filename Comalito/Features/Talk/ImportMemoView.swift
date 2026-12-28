import SwiftUI
import UniformTypeIdentifiers

/// Brings in recordings made elsewhere.
struct ImportMemoView: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false

    var body: some View {
        AddSheet(title: "Bring in a recipe you already recorded") {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("From Voice Memos")
                NumberedLine(1, "Open the recording in Voice Memos.")
                NumberedLine(2, "Tap the menu, then Share.")
                NumberedLine(3, "Choose Comal.")
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle("From Files")
                Text("Any audio or video file works. The original isn’t changed.")
                    .type(.supporting).foregroundStyle(Color.secondaryInk)
            }
        } action: {
            Button("Choose a file") { isChoosing = true }.buttonStyle(.primary)
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.audio, .movie]) { result in
            if case .success(let url) = result { model.importFile(url) }
        }
    }
}
