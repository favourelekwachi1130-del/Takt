import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

/// Sign in with Apple for optional cloud sync. There is no Takt password.
enum TaktCloudAuth {
    private static let tokenAccount = "takt.cloud.session"
    private static let userAccount = "takt.cloud.user"

    static var sessionToken: String? {
        readKeychain(account: tokenAccount)
    }

    static var userID: String? {
        readKeychain(account: userAccount)
    }

    static var isSignedIn: Bool {
        sessionToken != nil
    }

    static func store(session: TaktCloudAPI.Session) {
        writeKeychain(account: tokenAccount, value: session.token)
        writeKeychain(account: userAccount, value: session.user.id)
    }

    static func clear() {
        deleteKeychain(account: tokenAccount)
        deleteKeychain(account: userAccount)
    }

    static func makeNonce() -> (raw: String, hashed: String) {
        let raw = UUID().uuidString + UUID().uuidString
        let hashed = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return (raw, hashed)
    }

    static func completeSignIn(identityToken: String, nonce: String) async throws -> TaktCloudAPI.Session {
        let session = try await TaktCloudAPI.signInWithApple(identityToken: identityToken, nonce: nonce)
        store(session: session)
        return session
    }

    private static func writeKeychain(account: String, value: String) {
        deleteKeychain(account: account)
        let payload = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.presentationtimer.takt.cloud",
            kSecAttrAccount as String: account,
            kSecValueData as String: payload,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func readKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.presentationtimer.takt.cloud",
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.presentationtimer.takt.cloud",
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

final class TaktAppleSignInCoordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<(token: String, nonce: String), Error>?
    private var rawNonce = ""

    func signIn() async throws -> (token: String, nonce: String) {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let nonce = TaktCloudAuth.makeNonce()
            rawNonce = nonce.raw
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = []
            request.nonce = nonce.hashed
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard
            let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
            let tokenData = credential.identityToken,
            let token = String(data: tokenData, encoding: .utf8)
        else {
            continuation?.resume(throwing: TaktCloudAPI.APIError.invalidResponse)
            continuation = nil
            return
        }
        continuation?.resume(returning: (token, rawNonce))
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
