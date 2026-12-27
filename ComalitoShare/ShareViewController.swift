import ComalitoKit
import SwiftUI
import UIKit

/// Comal in the share sheet. It keeps what was shared and says so; the app does the rest.
@objc final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let items = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }
        let shared = SharedThing(items: items)
        let screen = UIHostingController(
            rootView: SavedView(shared: shared) { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )
        addChild(screen)
        screen.view.frame = view.bounds
        screen.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(screen.view)
        screen.didMove(toParent: self)
    }
}

private struct SavedView: View {
    var shared: SharedThing
    var done: () -> Void

    enum Outcome { case saving, saved(String?), failed(String) }
    @State private var outcome = Outcome.saving

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch outcome {
            case .saving:
                ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .saved(let name):
                Image(systemName: "checkmark")
                    .font(.title2.weight(.semibold)).foregroundStyle(Color.onIron)
                    .frame(width: 64, height: 64)
                    .background(Color.iron, in: .circle)
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
                Text("Saved to Comal").type(.screenTitle).accessibilityAddTraits(.isHeader)
                if let name { Text(verbatim: name).type(.button) }
                Text("The recipe is written when you open Comal.").type(.body).foregroundStyle(Color.secondaryInk)
                Spacer()
                button("Done")
            case .failed(let forms):
                Text("Comal can’t save this").type(.screenTitle).accessibilityAddTraits(.isHeader)
                Text("Share a link, text, photos or a video. If that’s what this was, try once more.")
                    .type(.body).foregroundStyle(Color.secondaryInk)
                // A screenshot of this is enough to find out what an app does differently.
                if !forms.isEmpty {
                    Text("Shared as \(forms)").type(.body).foregroundStyle(Color.secondaryInk)
                }
                Spacer()
                button("Close")
            }
        }
        .foregroundStyle(Color.ink)
        .padding(Space.margin)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.ground)
        .task {
            do {
                outcome = .saved(try await shared.save(to: .shared))
            } catch {
                let forms = (error as? SharedThing.Unusable)?.forms ?? [error.localizedDescription]
                outcome = .failed(forms.formatted(.list(type: .and)))
            }
        }
    }

    private func button(_ title: LocalizedStringKey) -> some View {
        Button(action: done) {
            Text(title).type(.primaryButton).foregroundStyle(Color.onAction)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Color.action, in: .capsule)
        }
        .buttonStyle(.plain)
    }
}
