import Foundation

/// Feedback goes through GitHub issues: Glance only opens the form in the browser with the versions
/// filled in, and the user decides what to write and whether to send it. The forms and the names of
/// their fields are in `.github/ISSUE_TEMPLATE`.
enum Feedback {
    case problem, idea

    func url(version: String, build: Int, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> URL {
        var components = URLComponents(string: "https://github.com/\(UpdateRelease.repository)/issues/new")!
        let glance = URLQueryItem(name: "version", value: "\(version) (\(build))")
        components.queryItems = switch self {
        case .problem: [URLQueryItem(name: "template", value: "bug.yml"), glance,
                        URLQueryItem(name: "system", value: "macOS \(system.majorVersion).\(system.minorVersion)")]
        case .idea: [URLQueryItem(name: "template", value: "idea.yml"), glance]
        }
        return components.url!
    }
}
