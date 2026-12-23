import Foundation

/// Why an account's usage couldn't be read. The panel, the notifications and the welcome screen
/// all decide from the case, never from the message text.
enum AccountProblem: Sendable, Equatable {
    /// No credentials at all (never signed in, or signed out).
    case notSignedIn
    /// The saved session can't be renewed any more.
    case sessionExpired
    /// The API refused the token (401/403).
    case tokenRejected
    /// Codex's 10-day access token ran out on that date. The session is still good: Codex renews the
    /// token by itself the next time it's used, so there's nothing to sign in to.
    case accessExpired(Date)
    /// The API is limiting requests (429); passes by itself.
    case rateLimited
    /// No network; passes by itself.
    case offline
    /// Another HTTP error from the API.
    case server(Int)
    /// The API answered something Glance doesn't understand.
    case unexpectedResponse
    /// A renewed token couldn't be saved, so the next launch may need a new sign-in.
    case tokenNotSaved
    /// The usage API answers in a format Glance doesn't know: Glance needs an update.
    case apiChanged

    /// The user has to sign in again; passing problems (rate limit, network) don't count.
    var needsLogin: Bool {
        switch self {
        case .notSignedIn, .sessionExpired, .tokenRejected: true
        default: false
        }
    }

    /// Only the user can fix it, by signing in or by using Codex.
    var needsUser: Bool {
        if case .accessExpired = self { return true }
        return needsLogin
    }

    /// Whether it's worth a notification. Someone who uses Codex renews an expired token without
    /// noticing, so that one waits three days (a weekend and a bit) before bothering anybody.
    func deservesAlert(now: Date) -> Bool {
        if case let .accessExpired(date) = self { return now.timeIntervalSince(date) >= 3 * 86_400 }
        return needsLogin
    }

    /// How long to wait before trying this account again, growing with each failure in a row
    /// (`failures` counts this one). Nil for problems that a retry won't fix.
    func retryDelay(failures: Int) -> TimeInterval? {
        let (first, longest): (TimeInterval, TimeInterval)
        switch self {
        case .offline: (first, longest) = (30, 300)        // 30 s, 1, 2, 4, then every 5 min
        case .rateLimited: (first, longest) = (300, 1800)  // 5, 10, 20, then every 30 min
        case .server: (first, longest) = (60, 900)         // 1, 2, 4, 8, then every 15 min
        default: return nil
        }
        return min(first * pow(2, Double(max(failures - 1, 0))), longest)
    }

    /// Network and API errors from `Support.http*`; anything else counts as an unexpected response.
    init(_ error: Error) {
        switch error {
        case FetchError.http(401), FetchError.http(403): self = .tokenRejected
        case FetchError.http(429): self = .rateLimited
        case let FetchError.http(code): self = .server(code)
        case FetchError.unknownFormat: self = .apiChanged
        case is URLError: self = .offline
        default: self = .unexpectedResponse
        }
    }

    /// Short message for the panel, with how to fix it when the user can (Markdown for the command).
    func message(for provider: Provider) -> String {
        let signIn = provider == .claude ? tr("ejecuta `claude` y escribe /login", "run `claude` and type /login")
                                         : tr("ejecuta `codex login`", "run `codex login`")
        switch self {
        case .notSignedIn: return tr("sin sesión iniciada: \(signIn)", "not signed in: \(signIn)")
        case .sessionExpired: return tr("sesión caducada: \(signIn)", "session expired: \(signIn)")
        case .tokenRejected: return tr("sesión rechazada: \(signIn)", "session rejected: \(signIn)")
        case .accessExpired: return tr("abre Codex y envía un mensaje para volver a leer tu uso",
                                       "open Codex and send a message to read your usage again")
        case .rateLimited: return tr("la API limita las consultas", "the API is rate limiting")
        case .offline: return tr("sin conexión", "offline")
        case let .server(code): return tr("error del servidor (\(code))", "server error (\(code))")
        case .unexpectedResponse: return tr("respuesta inesperada del servidor", "unexpected response from the server")
        case .tokenNotSaved: return tr("sesión renovada, pero no se pudo guardar", "session renewed but couldn't be saved")
        case .apiChanged: return tr("Glance necesita una actualización: la API de \(provider.title) ha cambiado",
                                    "Glance needs an update: \(provider.title)'s API has changed")
        }
    }
}
