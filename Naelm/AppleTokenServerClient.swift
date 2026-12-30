//
//  AppleTokenServerClient.swift
//  Naelm
//
//  Server client for Sign in with Apple token exchange/revocation.
//

import Foundation
import os

enum AppleTokenServerClient {

    static let baseURL = URL(string: "https://naelm-apple-token-revoke.naelm.workers.dev")!
    private static let requestTimeout: TimeInterval = 15

    @discardableResult
    static func storeAuthorizationCode(_ authorizationCode: String, identityToken: String, userID: String) async -> Bool {
        let payload = [
            "userID": userID,
            "authorizationCode": authorizationCode,
            "identityToken": identityToken
        ]
        return await send(path: "/apple/store-token", payload: payload)
    }

    /// Apple 토큰 철회 요청을 서버로 전송하고 성공 여부를 반환합니다.
    @discardableResult
    static func revoke(userID: String, identityToken: String, authorizationCode: String?) async -> Bool {
        var payload: [String: String] = [
            "userID": userID,
            "identityToken": identityToken
        ]
        if let authorizationCode {
            payload["authorizationCode"] = authorizationCode
        }
        return await send(path: "/apple/revoke", payload: payload)
    }

    private static func send(path: String, payload: [String: String]) async -> Bool {
        let url = baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload, options: [])

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    return true
                }
                AppLogger.auth.warning("Apple token server returned status: \(http.statusCode)")
                return false
            }
            return false
        } catch {
            AppLogger.auth.warning("Apple token server request failed: \(error.localizedDescription)")
            return false
        }
    }
}
