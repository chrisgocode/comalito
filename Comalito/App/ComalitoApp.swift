import ComalitoKit
import SwiftData
import SwiftUI
import UIKit

@main
struct ComalitoApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var start = Start()

    init() {
        let expanded = { (size: CGFloat, style: UIFont.TextStyle) in
            let traits: [UIFontDescriptor.TraitKey: Any] = [
                .weight: UIFont.Weight.semibold, .width: UIFont.Width.expanded,
            ]
            let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.addingAttributes([.traits: traits])
            return UIFontMetrics(forTextStyle: style).scaledFont(
                for: UIFont(descriptor: descriptor, size: size),
                maximumPointSize: 44
            )
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: expanded(30, .largeTitle)]
    }

    var body: some Scene {
        WindowGroup {
            switch start.result {
            case .success(let model):
                Group { if model.isWelcoming { WelcomeView() } else { RootView() } }
                    .environment(model)
                    .environment(model.player)
                    .environment(model.timers)
                    .environment(\.photos, PhotoLoader { await model.session.photo($0, $1) })
                    // Another account means other data everywhere, so every screen starts over.
                    .id(ObjectIdentifier(model.session.library))
                    .modelContainer(model.session.library.container)
                    .onAppear { delegate.open = { model.openMemo($0) } }
            case .failure:
                CannotOpenView()
            }
        }
    }
}

/// Opens the library once. If that fails, nothing is deleted or replaced: the files stay for the next version to read.
@Observable private final class Start {
    let result: Result<AppModel, any Error>

    init() {
        result = Result {
            let address = Bundle.main.object(forInfoDictionaryKey: "ComalitoAPIURL") as? String
            guard let server = address.flatMap(URL.init(string:)) else { throw CocoaError(.featureUnsupported) }
            #if DEBUG && targetEnvironment(simulator)
                let session = try Session(server: server, models: .samples)
                let model = AppModel(session: session)
                Demo.prepare(model)
                return model
            #else
                return AppModel(session: try Session(server: server))
            #endif
        }
    }
}

private struct CannotOpenView: View {
    var body: some View {
        Message(
            title: "Comal can’t open your recipes",
            text:
                "They are still on this iPhone. Restart it, check that it has free space, and look for an update in the App Store."
        ) {}
        .padding(Space.margin)
        .frame(maxHeight: .infinity)
        .background(Color.ground)
    }
}
