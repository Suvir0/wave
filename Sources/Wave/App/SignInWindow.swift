import AuthenticationServices
import WaveCore

/// Shows Tidal's login page in the system's secure sign-in window, which hands back only the callback address.
@MainActor
final class SignInWindow: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    func callAsFunction(_ url: URL) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            let s = ASWebAuthenticationSession(url: url, callback: .customScheme("wave")) { @Sendable back, error in
                if let back { c.resume(returning: back) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { c.resume(throwing: TidalAuthError.cancelled) }
                else { c.resume(throwing: error ?? TidalAuthError.badResponse) }
            }
            s.presentationContextProvider = self; session = s
            s.start()
        }
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor() }
}
