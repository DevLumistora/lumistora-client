import Foundation
import FirebaseAppCheck

enum AppCheckRequestAuthorizer {
    static func authorize(_ request: URLRequest) async throws -> URLRequest {
        let result = try await AppCheck.appCheck().token(forcingRefresh: false)
        var authorized = request
        authorized.setValue(result.token, forHTTPHeaderField: "X-Firebase-AppCheck")
        return authorized
    }

    static func authorize(
        _ request: URLRequest,
        completion: @escaping (Result<URLRequest, Error>) -> Void
    ) {
        AppCheck.appCheck().token(forcingRefresh: false) { result, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let token = result?.token, !token.isEmpty else {
                completion(.failure(BackendError.appCheckUnavailable))
                return
            }
            var authorized = request
            authorized.setValue(token, forHTTPHeaderField: "X-Firebase-AppCheck")
            completion(.success(authorized))
        }
    }
}
