import Foundation
import Testing
import UniformTypeIdentifiers

@testable import ComalitoKit

/// Every app shares a link in its own way.
@MainActor struct SharedThingTests {
    nonisolated private static let address = "https://youtube.com/shorts/ysM6PESI_M0?si=C9"

    enum Form: CaseIterable {
        case plainText, anyText, bytes, text, address, addressAsText, sentence, besideThumbnail, besideAttachments
    }

    private func item(_ form: Form) -> NSExtensionItem {
        let address = Self.address
        let item = NSExtensionItem()
        func provider(_ value: any NSSecureCoding, _ type: UTType) -> NSItemProvider {
            NSItemProvider(item: value, typeIdentifier: type.identifier)
        }
        switch form {
        case .plainText: item.attachments = [provider(address as NSString, .plainText)]
        case .anyText: item.attachments = [provider(address as NSString, .text)]
        case .bytes: item.attachments = [provider(Data(address.utf8) as NSData, .utf8PlainText)]
        case .text: item.attachments = [NSItemProvider(object: address as NSString)]
        case .address: item.attachments = [NSItemProvider(object: URL(string: address)! as NSURL)]
        case .addressAsText: item.attachments = [provider(address as NSString, .url)]
        case .sentence: item.attachments = [provider("Mira esto: \(address)" as NSString, .plainText)]
        case .besideThumbnail:
            item.attachments = [provider(Data([1]) as NSData, .png), provider(address as NSString, .plainText)]
        case .besideAttachments: item.attributedContentText = NSAttributedString(string: address)
        }
        return item
    }

    @Test(arguments: Form.allCases) func `a link is saved in whatever form an app shares it`(form: Form) async throws {
        let inbox = Inbox(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let name = try await SharedThing(items: [item(form)]).save(to: inbox)
        #expect(name == "youtube.com")
        #expect(inbox.items().map(\.source.kind) == [.link])
        #expect(inbox.items().first?.source.url?.absoluteString == Self.address)
    }

    @Test func `something else is refused by name`() async {
        let item = NSExtensionItem()
        item.attachments = [NSItemProvider(item: Data([1]) as NSData, typeIdentifier: UTType.mp3.identifier)]
        let inbox = Inbox(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let error = await #expect(throws: SharedThing.Unusable.self) {
            try await SharedThing(items: [item]).save(to: inbox)
        }
        #expect(error?.forms == [UTType.mp3.identifier])
        #expect(inbox.items().isEmpty)
    }
}
