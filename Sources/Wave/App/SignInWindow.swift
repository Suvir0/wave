import AuthenticationServices
import WaveCore

/// Shows Tidal's login page in the system's secure sign-in window, which hands back only the callback address.
@MainActor
final class SignInWindow: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    func callAsFunction(_ url: URL) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            let once = Once(c)
            let s = ASWebAuthenticationSession(url: url, callback: .customScheme("wave")) { @Sendable back, error in
                if let back { once.finish(.success(back)) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { once.finish(.failure(TidalAuthError.cancelled)) }
                else { once.finish(.failure(error ?? TidalAuthError.badResponse)) }
            }
            s.presentationContextProvider = self; session = s
            if !s.start() { once.finish(.failure(TidalAuthError.badResponse)) }
        }
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor() }
}
/// Answers a waiting sign-in exactly once, whether the window reports back or never opens.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<URL, Error>?
    init(_ c: CheckedContinuation<URL, Error>) { waiting = c }
    func finish(_ r: Result<URL, Error>) { lock.withLock { let c = waiting; waiting = nil; return c }?.resume(with: r) }
}
