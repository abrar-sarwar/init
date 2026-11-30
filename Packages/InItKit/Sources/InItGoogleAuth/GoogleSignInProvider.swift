#if canImport(UIKit) && canImport(GoogleSignIn)
    import CryptoKit
    import Foundation
    import GoogleSignIn
    import InItCore
    import UIKit

    /// Native Google account selection through the official GoogleSignIn SDK. Returns Google's ID token
    /// (bound to a nonce) for exchange with Supabase Auth. Only public client IDs are involved; there is
    /// no client secret in an iOS OAuth client.
    @MainActor
    public final class GoogleSignInProvider: FederatedSignInProviding {
        public let provider: IdentityProvider = .google
        private let clientID: String
        private let serverClientID: String?

        public nonisolated init(clientID: String, serverClientID: String?) {
            self.clientID = clientID
            self.serverClientID = serverClientID
        }

        public var isConfigured: Bool {
            !clientID.isEmpty
        }

        public func signIn() async throws -> FederatedCredential {
            guard let presenter = Self.topViewController() else {
                throw AuthError.unavailable(reason: "No window to present Google sign-in.")
            }
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID, serverClientID: serverClientID)
            let rawNonce = Self.randomNonce()
            let hashed = SHA256.hash(data: Data(rawNonce.utf8)).map { String(format: "%02x", $0) }.joined()
            do {
                let result = try await GIDSignIn.sharedInstance.signIn(
                    withPresenting: presenter,
                    hint: nil,
                    additionalScopes: nil,
                    nonce: hashed
                )
                guard let idToken = result.user.idToken?.tokenString else {
                    throw AuthError.unavailable(reason: "Google didn't return an identity token.")
                }
                let profile = result.user.profile
                return FederatedCredential(
                    provider: .google,
                    idToken: idToken,
                    accessToken: result.user.accessToken.tokenString,
                    rawNonce: rawNonce,
                    email: profile?.email,
                    displayName: profile?.name,
                    avatarURL: (profile?.hasImage ?? false) ? profile?.imageURL(withDimension: 256) : nil
                )
            } catch let error as AuthError {
                throw error
            } catch let error as NSError where error.domain == kGIDSignInErrorDomain && error.code == GIDSignInError.canceled.rawValue {
                throw AuthError.cancelled
            } catch let error as NSError where error.domain == NSURLErrorDomain {
                throw AuthError.unavailable(reason: "Check your connection and try again.")
            } catch {
                throw AuthError.unavailable(reason: "Google sign-in didn't complete.")
            }
        }

        public func signOut() {
            GIDSignIn.sharedInstance.signOut()
        }

        /// Forward OAuth redirect URLs from the app's `onOpenURL`.
        @discardableResult
        public nonisolated static func handle(_ url: URL) -> Bool {
            GIDSignIn.sharedInstance.handle(url)
        }

        private static func topViewController() -> UIViewController? {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            var top = scene?.keyWindow?.rootViewController
            while let presented = top?.presentedViewController {
                top = presented
            }
            return top
        }

        private static func randomNonce(length: Int = 32) -> String {
            let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
            var generator = SystemRandomNumberGenerator()
            return String((0 ..< length).map { _ in alphabet.randomElement(using: &generator)! })
        }
    }
#endif
