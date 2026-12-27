import Foundation

/// An answer from the server that isn't success.
public struct ServerError: Error, Hashable, Sendable {
    public var status: Int
    /// A stable code, such as "handle_taken". The app chooses the words.
    public var code: String

    /// Trying again later may work.
    public var isTemporary: Bool { status >= 500 || status == 429 || status == 408 }
}

/// Talks to the Comal server. Signs requests and renews access tokens by itself.
public actor API {
    public nonisolated let baseURL: URL
    private let session: URLSession
    private var refreshToken: String?
    private var access: (token: String, expires: Date)?
    private var renewal: Task<String, any Error>?

    public init(baseURL: URL, account: Account?) {
        self.baseURL = baseURL
        refreshToken = account?.refreshToken
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration)
    }

    // MARK: - Signing in

    private struct SignInReply: Decodable {
        struct User: Decodable {
            var id: UUID
            var name: String?
            var handle: String?
        }

        var accessToken: String
        var expiresIn: Double
        var refreshToken: String
        var user: User
    }

    public func signIn(identityToken: String, nonce: String, authorizationCode: String) async throws -> Account {
        try await signIn(
            path: "/v1/auth/apple",
            body: ["identityToken": identityToken, "nonce": nonce, "authorizationCode": authorizationCode]
        )
    }

    /// Works only against a server running on this Mac.
    public func signInForDevelopment(name: String) async throws -> Account {
        try await signIn(path: "/v1/auth/dev", body: ["name": name])
    }

    private func signIn(path: String, body: [String: String]) async throws -> Account {
        let reply: SignInReply = try decode(await send(makeRequest("POST", path, body: JSON.encode(body))))
        refreshToken = reply.refreshToken
        access = (reply.accessToken, .now.addingTimeInterval(reply.expiresIn))
        return Account(
            userID: reply.user.id,
            name: reply.user.name,
            handle: reply.user.handle,
            refreshToken: reply.refreshToken
        )
    }

    /// Ends this phone's session. If the server can't be reached the token simply expires on its own.
    public func signOut() async {
        if let refreshToken {
            _ = try? await send(
                makeRequest("POST", "/v1/auth/signout", body: JSON.encode(["refreshToken": refreshToken]))
            )
        }
        refreshToken = nil
        access = nil
    }

    // MARK: - Requests

    func get<Reply: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> Reply {
        try decode(await authorized(makeRequest("GET", path, query: query)))
    }

    func call(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 30) async throws {
        var request = makeRequest(method, path, body: body)
        request.timeoutInterval = timeout
        _ = try await authorized(request)
    }

    /// A photo that is sent while somebody waits, not with the library's own.
    func upload(_ photo: Data, to path: String) async throws {
        var request = makeRequest("PUT", path, body: photo)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        _ = try await authorized(request)
    }

    /// `timeout` is how long the server may think before it answers.
    func call<Reply: Decodable>(
        _ method: String,
        _ path: String,
        body: Data,
        timeout: TimeInterval = 30
    ) async throws -> Reply {
        var request = makeRequest(method, path, body: body)
        request.timeoutInterval = timeout
        return try decode(await authorized(request))
    }

    func data(_ path: String) async throws -> Data { try await authorized(makeRequest("GET", path)) }

    /// For anything a signed-out reader may see too.
    func publicData(_ path: String) async throws -> Data {
        let request = makeRequest("GET", path)
        return refreshToken == nil ? try await send(request) : try await authorized(request)
    }

    /// A signed request for a background upload, which runs outside this process.
    func signedUpload(_ path: String) async throws -> URLRequest {
        var request = makeRequest("PUT", path)
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func authorized(_ request: URLRequest) async throws -> Data {
        var signed = request
        signed.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        do {
            return try await send(signed)
        } catch let error as ServerError where error.status == 401 {
            // The clock may be off, or the token was cut short. One fresh try.
            access = nil
            signed.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
            return try await send(signed)
        }
    }

    /// Requests made at the same time share one renewal.
    private func accessToken() async throws -> String {
        if let access, access.expires > .now.addingTimeInterval(60) { return access.token }
        if let renewal { return try await renewal.value }
        guard let refreshToken else { throw ServerError(status: 401, code: "signed_out") }
        let task = Task {
            struct Reply: Decodable {
                var accessToken: String
                var expiresIn: Double
            }
            let request = makeRequest("POST", "/v1/auth/refresh", body: JSON.encode(["refreshToken": refreshToken]))
            let reply: Reply = try decode(await send(request))
            access = (reply.accessToken, .now.addingTimeInterval(reply.expiresIn))
            return reply.accessToken
        }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    private nonisolated func makeRequest(
        _ method: String,
        _ path: String,
        query: [String: String] = [:],
        body: Data? = nil
    ) -> URLRequest {
        var url = baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Reply: Decodable {
                struct Detail: Decodable { var code: String }
                var error: Detail
            }
            throw ServerError(status: status, code: JSON.decode(Reply.self, from: data)?.error.code ?? "unknown")
        }
        return data
    }

    private nonisolated func decode<Reply: Decodable>(_ data: Data) throws -> Reply {
        try JSONDecoder().decode(Reply.self, from: data)
    }
}
