import SwiftUI

extension View {
    /// Shows problems and the sign-in sheet over this screen while it is the innermost one.
    /// A view under a sheet can't present anything, so every sheet that can cause either needs this.
    func presentsMessages(isRoot: Bool = false) -> some View { modifier(MessageHost(isRoot: isRoot)) }
}

private struct MessageHost: ViewModifier {
    var isRoot: Bool

    @Environment(AppModel.self) private var model
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let isInnermost = isRoot ? model.messageHosts.isEmpty : model.messageHosts.last == id
        content
            .sheet(
                item: Binding(
                    get: { isInnermost ? model.signIn : nil },
                    set: { if $0 == nil, isInnermost { model.signIn = nil } }
                )
            ) { SignInView(request: $0) }
            .alert(
                Text(model.problem ?? ""),
                isPresented: Binding(
                    get: { isInnermost && model.problem != nil },
                    set: { if !$0 { model.problem = nil } }
                )
            ) {
                Button("OK") {}
            }
            .onAppear { if !isRoot, !model.messageHosts.contains(id) { model.messageHosts.append(id) } }
            .onDisappear { model.messageHosts.removeAll { $0 == id } }
    }
}
