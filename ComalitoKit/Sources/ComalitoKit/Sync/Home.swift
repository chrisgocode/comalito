import Foundation

/// What an invitation says before somebody joins.
public struct Invitation: Codable, Hashable, Sendable {
    public var household: String
    public var invitedBy: String?

    /// Where to send it. Opens the app, or a page that says what Comal is.
    public static func link(_ token: String, from server: URL) -> URL { server.appending(path: "h/\(token)") }
}

/// One that nobody has used yet.
public struct OpenInvitation: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var expiresAt: Int
    public var invitedBy: String?
    /// Only for the one that was just made. The server doesn't keep it.
    public var token: String?

    public var expires: Date { Date(milliseconds: expiresAt) }
}

extension API {
    public func invitation(_ token: String) async throws -> Invitation {
        try JSONDecoder().decode(Invitation.self, from: await publicData("/v1/public/invitations/\(token)"))
    }

    public func invite() async throws -> OpenInvitation {
        try await call("POST", "/v1/household/invitations", body: Data("{}".utf8))
    }

    public func openInvitations() async throws -> [OpenInvitation] {
        struct Reply: Decodable { var invitations: [OpenInvitation] }
        let reply: Reply = try await get("/v1/household/invitations")
        return reply.invitations
    }

    public func cancelInvitation(_ id: UUID) async throws {
        try await call("DELETE", "/v1/household/invitations/\(id)")
    }

    func startHousehold(_ id: UUID, name: String, you: String) async throws {
        struct Body: Encodable {
            var id: UUID
            var name: String
            var you: String
        }
        try await call("POST", "/v1/household", body: JSON.encode(Body(id: id, name: name, you: you)))
    }

    func join(_ token: String, you: String) async throws {
        try await call("POST", "/v1/household/join", body: JSON.encode(["token": token, "you": you]))
    }

    func updateHousehold(name: String?, tableSize: Int?) async throws {
        struct Body: Encodable {
            var name: String?
            var tableSize: Int?
        }
        try await call("PATCH", "/v1/household", body: JSON.encode(Body(name: name, tableSize: tableSize)))
    }

    func updateMe(name: String?, showsPlates: Bool?) async throws {
        struct Body: Encodable {
            var name: String?
            var showsPlates: Bool?
        }
        try await call("PATCH", "/v1/household/me", body: JSON.encode(Body(name: name, showsPlates: showsPlates)))
    }

    func removeFromHousehold(_ person: UUID) async throws {
        try await call("DELETE", "/v1/household/people/\(person)")
    }

    func platePhoto(_ meal: UUID, _ size: Library.PhotoSize) async throws -> Data {
        try await data("/v1/household/plates/\(meal)/\(size.rawValue)")
    }
}

extension SyncEngine {
    /// Everything on this phone goes first, so nothing it planned stays behind.
    public func startHousehold(_ id: UUID, name: String, you: String) async throws {
        try await changeHome { try await $0.startHousehold(id, name: name, you: you) }
    }

    public func join(_ token: String, you: String) async throws {
        try await changeHome { try await $0.join(token, you: you) }
    }

    public func updateHousehold(name: String? = nil, tableSize: Int? = nil) async throws {
        try await changeHome { try await $0.updateHousehold(name: name, tableSize: tableSize) }
    }

    public func updateMe(name: String? = nil, showsPlates: Bool? = nil) async throws {
        try await changeHome { try await $0.updateMe(name: name, showsPlates: showsPlates) }
    }

    /// Leaving, or removing somebody else.
    public func removeFromHousehold(_ person: UUID) async throws {
        try await changeHome { try await $0.removeFromHousehold(person) }
    }

    /// Keeps asking what the others do, for as long as a shared list is on screen: often while somebody is busy with
    /// it, rarely otherwise, and never for somebody who is alone.
    public func followHome() async {
        while !Task.isCancelled {
            let isBusy = lastHomeNews.map { $0 > .now.addingTimeInterval(-120) } ?? false
            try? await Task.sleep(for: .seconds(isBusy ? 4 : 15))
            guard !Task.isCancelled else { return }
            await lookHome()
        }
    }
}
