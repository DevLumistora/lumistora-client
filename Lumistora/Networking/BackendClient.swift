//
//  BackendClient.swift
//  Lumistora
//
//  Thin HTTP client for the Capsule Share service. Every request carries a
//  Firebase ID token (identity) and an App Check token (app integrity), matching
//  what the service enforces server-side.
//

import Foundation
import FirebaseAppCheck

enum BackendError: Error, LocalizedError {
    case notAuthenticated
    case appCheckUnavailable
    case http(code: String, message: String, status: Int)
    case transport(String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .notAuthenticated: return "Please sign in to continue."
        case .appCheckUnavailable: return "Could not verify app integrity. Try again."
        case .http(_, let message, _): return message
        case .transport(let m): return m
        case .decoding: return "Unexpected response from the server."
        }
    }

    /// The stable machine code from the service envelope, when present.
    var apiCode: String? {
        if case let .http(code, _, _) = self { return code }
        return nil
    }
}

final class BackendClient {
    static let shared = BackendClient()

    private let session: URLSession
    private let baseURL: URL

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)
        self.baseURL = AppConfiguration.capsuleServiceURL
    }

    // MARK: - Public verbs

    func get<Response: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Response {
        try await perform(method: "GET", path: path, query: query, bodyData: nil)
    }

    func post<Body: Encodable, Response: Decodable>(_ path: String, body: Body) async throws -> Response {
        try await perform(method: "POST", path: path, query: [], bodyData: try JSONEncoder().encode(body))
    }

    func post<Response: Decodable>(_ path: String) async throws -> Response {
        try await perform(method: "POST", path: path, query: [], bodyData: nil)
    }

    func delete<Response: Decodable>(_ path: String) async throws -> Response {
        try await perform(method: "DELETE", path: path, query: [], bodyData: nil)
    }

    func uploadEncryptedPhoto(_ data: Data, path: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        for (key, value) in try await authHeaders() { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = data
        let (body, response) = try await rawPerform(request)
        try Self.throwIfError(data: body, response: response)
    }

    func downloadEncryptedPhoto(path: String) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "GET"
        for (key, value) in try await authHeaders() { request.setValue(value, forHTTPHeaderField: key) }
        let (body, response) = try await rawPerform(request)
        try Self.throwIfError(data: body, response: response)
        return body
    }

    /// Streams a raw blob (the encrypted capsule) for an accepted share's ticket.
    func downloadBlob(path: String, ticket: String) async throws -> Data {
        let cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var components = URLComponents(
            url: baseURL.appendingPathComponent(cleanPath), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        // Blob download is authorized by the ticket; still attach App Check.
        request.setValue(try await appCheckToken(), forHTTPHeaderField: "X-Firebase-AppCheck")

        let (data, response) = try await rawPerform(request)
        try Self.throwIfError(data: data, response: response)
        return data
    }

    // MARK: - Auth headers

    private func authHeaders() async throws -> [String: String] {
        let idToken: String
        do {
            idToken = try await AuthManager.shared.currentIDToken()
        } catch {
            throw BackendError.notAuthenticated
        }
        let appCheckToken = try await appCheckToken()
        return [
            "Authorization": "Bearer \(idToken)",
            "X-Firebase-AppCheck": appCheckToken,
        ]
    }

    private func appCheckToken() async throws -> String {
        do {
            let token = try await AppCheck.appCheck().token(forcingRefresh: false)
            return token.token
        } catch {
            throw BackendError.appCheckUnavailable
        }
    }

    // MARK: - Core

    private func perform<Response: Decodable>(
        method: String,
        path: String,
        query: [URLQueryItem],
        bodyData: Data?
    ) async throws -> Response {
        var components = URLComponents(
            url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }

        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in try await authHeaders() { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = bodyData

        let (data, response) = try await rawPerform(request)
        try Self.throwIfError(data: data, response: response)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw BackendError.decoding
        }
    }

    private func rawPerform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw BackendError.transport(error.localizedDescription)
        }
    }

    private static func throwIfError(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if let env = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data) {
                throw BackendError.http(code: env.error.code, message: env.error.message, status: http.statusCode)
            }
            throw BackendError.http(code: "HTTP_\(http.statusCode)",
                                    message: "Request failed (\(http.statusCode)).",
                                    status: http.statusCode)
        }
    }
}
