import ComalitoKit
import SwiftUI

/// Nobody tells the recipe, so its video is all there is. Asked once, showing the very pictures that would be sent.
struct NeedsPicturesView: View {
    var memo: MemoRecord

    @Environment(AppModel.self) private var model
    @State private var pictures: [UIImage] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Message(title: "The video doesn’t say how to make it", text: explanation) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let page = memo.source?.cooksPage {
                            Link(destination: page) { Label("Open the cook’s own recipe", systemImage: "book") }
                        }
                        PageLink(source: memo.source)
                    }
                    .buttonStyle(.secondaryFill).padding(.top, 6)
                }
                .padding(.horizontal, Space.margin)
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("What is sent").padding(.horizontal, Space.margin)
                    strip
                    Text(
                        "These pictures and the video’s words go to Comal’s server, where a language model at Cloudflare looks at them. They aren’t kept. From now on Comal does this whenever a video doesn’t tell its recipe. You can change that in Settings."
                    )
                    .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.horizontal, Space.margin)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.vertical, Space.margin)
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 4) {
                Button("Work it out", action: workOut).buttonStyle(.primary)
                Button("Write it yourself") { model.save { try model.session.memos.writeByHand(memo.id) } }
                    .type(.button).foregroundStyle(Color.ink).frame(minHeight: 48)
            }
            .padding(.horizontal, Space.margin)
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { DeleteMemoButton(id: memo.id) } }
        .task { pictures = model.library.stills(ofMemo: memo.id).compactMap(UIImage.init(data:)) }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(pictures, id: \.self) { picture in
                    Image(uiImage: picture).resizable().scaledToFit()
                        .frame(height: 148).clipShape(.rect(cornerRadius: 8))
                }
            }
            .frame(height: 148)
            .padding(.horizontal, Space.margin)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement()
        .accessibilityLabel("\(pictures.count) pictures from the video")
    }

    private var explanation: LocalizedStringKey {
        if let site = memo.source?.cooksPage?.host() {
            return
                "The cook’s own recipe is on \(site), but Comal couldn’t read it there. It may be for subscribers. Comal can also look at the video and work out a recipe from what it shows. The amounts will be estimates."
        }
        return memo.source?.kind == .link
            ? "Comal found no recipe in its words, in the cook’s comments or behind their links. It can look at the video and work out a recipe from what it shows. The amounts will be estimates."
            : "Comal found no recipe in what is said or written. It can look at the video and work out a recipe from what it shows. The amounts will be estimates."
    }

    private func workOut() {
        let id = memo.id
        model.signedIn(for: .sendPictures) {
            model.sendsPictures = true
            model.write(id)
        }
    }
}
