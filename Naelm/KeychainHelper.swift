//
//  KeychainHelper.swift
//  Naelm
//
//  Created by 김동진 on 4/4/26.
//
//  Keychain 저장/조회 유틸리티.
//  ──────────────────────────────────────────────
//  Security 프레임워크를 사용하여 Sign in with Apple의
//  userIdentifier를 안전하게 저장합니다.
//  앱 삭제 후에도 Keychain 데이터는 유지됩니다.
//  ──────────────────────────────────────────────

import Foundation
import Security
import os

/// Keychain 기본 CRUD 래퍼.
final class KeychainHelper {

    // MARK: - Constants

    /// Keychain 서비스 식별자
    private static let service = "com.toeigo.auth"

    /// userIdentifier 저장 키
    static let userIDKey = "apple_user_identifier"

    /// Sign in with Apple authorizationCode 저장 키 (토큰 취소 용도)
    static let authCodeKey = "apple_authorization_code"

    // MARK: - Save

    /// Keychain에 문자열 값을 저장합니다.
    /// 이미 같은 키가 있으면 원자적으로 업데이트합니다.
    @discardableResult
    static func save(key: String, value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        // ARCH FIX: ThisDeviceOnly prevents keychain items from being restored to a different device via backup
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(addQuery as CFDictionary, nil)

        if status == errSecDuplicateItem {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
            if updateStatus == errSecSuccess {
                AppLogger.keychain.debug("Updated key: \(key)")
                return true
            }
            AppLogger.keychain.error("Update failed for key: \(key), status: \(updateStatus)")
            return false
        } else if status == errSecSuccess {
            AppLogger.keychain.debug("Saved key: \(key)")
            return true
        } else {
            AppLogger.keychain.error("Save failed for key: \(key), status: \(status)")
            return false
        }
    }

    // MARK: - Read

    /// Keychain에서 문자열 값을 읽습니다.
    static func read(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }

        return value
    }

    // MARK: - Delete

    /// Keychain에서 항목을 삭제합니다.
    @discardableResult
    static func delete(key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]

        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Exists

    /// Keychain에 해당 키가 존재하는지 확인합니다.
    static func exists(key: String) -> Bool {
        return read(key: key) != nil
    }
}
