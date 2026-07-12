import SwiftUI
import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

@MainActor
final class Tone3000Client: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var connected = false
    @Published var busy = false
    @Published var errorMessage: String?
    @Published var searchResults: [Tone] = []
    @Published var selectedTone: Tone?
    @Published var models: [ToneModel] = []

    private static let publishableKey = "t3k_pub_3xtHaiQICasZYH_HT9ao6Z9bcKnQUZhq"
    private let base = URL(string: "https://www.tone3000.com/api/v1")!
    private let redirectURI = "tonelibrary://oauth/callback"
    private let defaults = UserDefaults.standard

    private var authSession: ASWebAuthenticationSession?
    private var pendingOAuthState: String?
    private var pendingPKCEVerifier: String?
    private var handledAuthorizationCode: String?
    private var restoringSession = false

    private var accessToken: String? {
        get { defaults.string(forKey: "t3kAccessToken") }
        set { defaults.set(newValue, forKey: "t3kAccessToken") }
    }

    private var refreshToken: String? {
        get { defaults.string(forKey: "t3kRefreshToken") }
        set { defaults.set(newValue, forKey: "t3kRefreshToken") }
    }

    private var expiresAt: Date {
        get { defaults.object(forKey: "t3kExpiresAt") as? Date ?? .distantPast }
        set { defaults.set(newValue, forKey: "t3kExpiresAt") }
    }

    override init() {
        super.init()
        connected = accessToken != nil || refreshToken != nil
    }

    /// Restores a previous authorization automatically. The first authorization
    /// still requires the user to approve ToneLibrary in the browser once.
    func restoreSession() async {
        guard !restoringSession else { return }
        guard accessToken != nil || refreshToken != nil else {
            connected = false
            return
        }

        restoringSession = true
        defer { restoringSession = false }

        do {
            _ = try await validAccessToken()
            connected = true
        } catch {
            disconnect()
            errorMessage = "Your saved TONE3000 session expired. Select Connect to authorize again."
        }
    }

    func connect(selectTone: Bool = false) {
        errorMessage = nil
        authSession?.cancel()

        let verifier = Self.randomURLSafe(length: 64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        let state = UUID().uuidString

        pendingPKCEVerifier = verifier
        pendingOAuthState = state
        handledAuthorizationCode = nil

        // Keep a disk-backed fallback in case macOS recreates the scene while
        // authorization is in progress. ASWebAuthenticationSession remains the
        // primary owner of the callback.
        defaults.set(verifier, forKey: "pkceVerifier")
        defaults.set(state, forKey: "oauthState")

        var components = URLComponents(
            url: base.appendingPathComponent("oauth/authorize"),
            resolvingAgainstBaseURL: false
        )!

        var queryItems = [
            URLQueryItem(name: "client_id", value: Self.publishableKey),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]

        if selectTone {
            queryItems += [
                URLQueryItem(name: "prompt", value: "select_tone"),
                URLQueryItem(name: "format", value: "nam")
            ]
        }
        components.queryItems = queryItems

        guard let authorizationURL = components.url else {
            errorMessage = "Could not create the TONE3000 authorization URL."
            return
        }

        let session = ASWebAuthenticationSession(
            url: authorizationURL,
            callbackURLScheme: "tonelibrary"
        ) { [weak self] callbackURL, error in
            Task { @MainActor in
                guard let self else { return }
                defer { self.authSession = nil }

                if let authenticationError = error as? ASWebAuthenticationSessionError,
                   authenticationError.code == .canceledLogin {
                    return
                }

                if let error {
                    self.errorMessage = "TONE3000 authorization failed: \(error.localizedDescription)"
                    return
                }

                guard let callbackURL else {
                    self.errorMessage = "TONE3000 did not return an authorization callback."
                    return
                }

                await self.handleCallback(callbackURL)
            }
        }

        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session

        if !session.start() {
            authSession = nil
            errorMessage = "Could not start the TONE3000 sign-in session."
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }

    func handleCallback(_ url: URL) async {
        guard url.scheme?.lowercased() == "tonelibrary" else { return }

        let values = Self.callbackValues(from: url)
        let expectedState = pendingOAuthState ?? defaults.string(forKey: "oauthState")
        let returnedState = values["state"]

        guard let expectedState, let returnedState,
              Self.constantTimeEqual(expectedState, returnedState) else {
            errorMessage = "OAuth state mismatch. The callback was not created by this sign-in session. Close any older copies of ToneLibrary and try Connect again."
            return
        }

        if let error = values["error"] {
            clearPendingAuthorization()
            errorMessage = values["error_description"] ?? error
            return
        }

        guard let code = values["code"] else {
            clearPendingAuthorization()
            errorMessage = "TONE3000 returned without an authorization code."
            return
        }

        // SwiftUI can deliver the same deep link to more than one scene. Only
        // exchange a short-lived authorization code once.
        guard handledAuthorizationCode != code else { return }
        handledAuthorizationCode = code

        guard let verifier = pendingPKCEVerifier ?? defaults.string(forKey: "pkceVerifier") else {
            clearPendingAuthorization()
            errorMessage = "The PKCE verifier is missing. Select Connect and try again."
            return
        }

        do {
            try await exchange(code: code, verifier: verifier)
            clearPendingAuthorization()

            if let id = values["tone_id"].flatMap(Int.init) {
                selectedTone = try await getTone(id)
                models = try await listModels(toneID: id, architecture: nil)
            }
        } catch {
            clearPendingAuthorization()
            errorMessage = error.localizedDescription
        }
    }

    func disconnect() {
        authSession?.cancel()
        authSession = nil
        clearPendingAuthorization()
        accessToken = nil
        refreshToken = nil
        expiresAt = .distantPast
        connected = false
    }

    func search(_ query: String, gear: String? = nil, architecture: String? = nil, order: String? = nil) async {
        busy = true
        defer { busy = false }
        do {
            searchResults = try await searchPage(query, gear: gear, architecture: architecture, order: order, page: 1, pageSize: 25).data
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func searchAll(_ query: String, gear: String? = nil, architecture: String? = nil, order: String? = nil) async throws -> [Tone] {
        let first = try await searchPage(query, gear: gear, architecture: architecture, order: order, page: 1, pageSize: 25)
        var tones = first.data
        let pages = max(first.totalPages ?? 1, 1)
        guard pages > 1 else { return tones }

        for pageNumber in 2...pages {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 700_000_000)
            let page = try await searchPage(query, gear: gear, architecture: architecture, order: order, page: pageNumber, pageSize: 25)
            tones.append(contentsOf: page.data)
        }
        return tones
    }

    private func searchPage(_ query: String, gear: String?, architecture: String?, order: String?, page: Int, pageSize: Int) async throws -> Page<Tone> {
        var items = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "page_size", value: String(pageSize))
        ]
        if let gear, !gear.isEmpty { items.append(URLQueryItem(name: "gears", value: gear)) }
        if let architecture, !architecture.isEmpty { items.append(URLQueryItem(name: "architecture", value: architecture)) }
        if let order, !order.isEmpty { items.append(URLQueryItem(name: "sort", value: order)) }
        return try await request(path: "tones/search", query: items)
    }

    func loadTone(_ tone: Tone, architecture: String? = nil) async {
        selectedTone = tone
        busy = true
        defer { busy = false }
        do {
            models = try await listModels(toneID: tone.id, architecture: architecture)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func getTone(_ id: Int) async throws -> Tone {
        try await request(path: "tones/\(id)")
    }

    func listModels(toneID: Int, architecture: String?) async throws -> [ToneModel] {
        var query = [
            URLQueryItem(name: "tone_id", value: String(toneID)),
            URLQueryItem(name: "page_size", value: "100")
        ]
        if let architecture, !architecture.isEmpty {
            query.append(URLQueryItem(name: "architecture", value: architecture))
        }
        let page: Page<ToneModel> = try await request(path: "models", query: query)
        return page.data
    }

    func download(_ model: ToneModel) async throws -> (Data, String) {
        guard let url = URL(string: model.modelURL) else {
            throw APIError.message("Invalid download URL")
        }
        let token = try await validAccessToken()
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.validate(response, data: data)
        let suggested = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?
            .filenameFromContentDisposition ?? model.name
        return (data, suggested)
    }

    private func exchange(code: String, verifier: String) async throws {
        let fields = [
            "grant_type": "authorization_code",
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": redirectURI,
            "client_id": Self.publishableKey
        ]
        try await tokenRequest(fields)
    }

    private func refresh() async throws {
        guard let refreshToken else {
            throw APIError.message("Please reconnect to TONE3000.")
        }
        try await tokenRequest([
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": Self.publishableKey
        ])
    }

    private func tokenRequest(_ fields: [String: String]) async throws {
        var request = URLRequest(url: base.appendingPathComponent("oauth/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = fields
            .map { "\($0.key.urlEncoded)=\($0.value.urlEncoded)" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.validate(response, data: data)
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        accessToken = token.accessToken
        refreshToken = token.refreshToken
        expiresAt = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
        connected = true
    }

    private func validAccessToken() async throws -> String {
        if let accessToken, expiresAt > Date() {
            return accessToken
        }

        if refreshToken != nil {
            try await refresh()
        }

        guard let accessToken else {
            connected = false
            throw APIError.message("Connect to TONE3000 first.")
        }
        return accessToken
    }

    private func request<T: Decodable>(path: String, query: [URLQueryItem] = []) async throws -> T {
        let token = try await validAccessToken()
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query

        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.validate(response, data: data)
        let decoder = JSONDecoder()

        do {
            return try decoder.decode(T.self, from: data)
        } catch let decodingError as DecodingError {
            throw APIError.message(Self.describe(decodingError, data: data))
        }
    }

    private func clearPendingAuthorization() {
        pendingOAuthState = nil
        pendingPKCEVerifier = nil
        handledAuthorizationCode = nil
        defaults.removeObject(forKey: "oauthState")
        defaults.removeObject(forKey: "pkceVerifier")
    }

    private static func callbackValues(from url: URL) -> [String: String] {
        var result: [String: String] = [:]
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            for item in components.queryItems ?? [] {
                if let value = item.value { result[item.name] = value }
            }

            // Some OAuth implementations return parameters in the fragment.
            if let fragment = components.fragment,
               let fragmentComponents = URLComponents(string: "?\(fragment)") {
                for item in fragmentComponents.queryItems ?? [] {
                    if let value = item.value { result[item.name] = value }
                }
            }
        }
        return result
    }

    private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        guard left.count == right.count else { return false }
        var difference: UInt8 = 0
        for index in left.indices {
            difference |= left[index] ^ right[index]
        }
        return difference == 0
    }

    private static func validate(_ response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw APIError.message(String(data: data, encoding: .utf8) ?? "TONE3000 request failed")
        }
    }

    private static func describe(_ error: DecodingError, data: Data) -> String {
        let path: [CodingKey]
        let detail: String

        switch error {
        case .keyNotFound(let key, let context):
            path = context.codingPath + [key]
            detail = "Missing API field '\(key.stringValue)'."
        case .typeMismatch(let type, let context):
            path = context.codingPath
            detail = "Unexpected value type; expected \(type)."
        case .valueNotFound(let type, let context):
            path = context.codingPath
            detail = "Missing value; expected \(type)."
        case .dataCorrupted(let context):
            path = context.codingPath
            detail = context.debugDescription
        @unknown default:
            path = []
            detail = error.localizedDescription
        }

        let location = path.map(\.stringValue).joined(separator: ".")
        let preview = String(data: data, encoding: .utf8)
            .map { String($0.prefix(600)) } ?? "<non-text response>"
        return "TONE3000 response could not be decoded. \(detail)" +
            (location.isEmpty ? "" : " Location: \(location).") +
            " Response preview: \(preview)"
    }

    private static func randomURLSafe(length: Int) -> String {
        String((0..<length).map { _ in
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~".randomElement()!
        })
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

enum APIError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        if case .message(let message) = self { return message }
        return nil
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension String {
    var urlEncoded: String {
        addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&="))
        ) ?? self
    }

    var filenameFromContentDisposition: String? {
        guard let range = range(of: "filename=") else { return nil }
        return String(self[range.upperBound...])
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    }
}
