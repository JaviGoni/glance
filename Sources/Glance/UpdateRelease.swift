import Foundation

/// A Glance version published on GitHub Releases, ready to download.
struct UpdateRelease: Equatable, Sendable {
    /// The icon for "there's a new version", in the menu bar and the panel.
    static let symbol = "arrow.down.to.line.circle.fill"
    static let repository = "JaviGoni/glance"
    static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let pageURL = URL(string: "https://github.com/\(repository)/releases/latest")!
    /// Glance is a few MB; anything far bigger isn't Glance.
    static let maxBytes = 100_000_000

    let version: String
    let build: Int
    let download: URL
    let bytes: Int
    /// SHA-256 GitHub computed when the zip was uploaded, in lowercase hex.
    let sha256: String

    /// From GitHub's "latest release" JSON. The version comes from the zip's name
    /// ("Glance-0.3-34.zip", as release.sh writes it), so the tag can be anything.
    /// Nil without such a zip, without its checksum, or if it isn't hosted in this repository.
    init?(json: [String: Any], downloadBase: String = "https://github.com/\(repository)/releases/download/") {
        for asset in json["assets"] as? [[String: Any]] ?? [] {
            guard let name = asset["name"] as? String,
                  let match = name.wholeMatch(of: /Glance-(\d+(?:\.\d+)*)-(\d+)\.zip/),
                  let build = Int(match.2),
                  let link = asset["browser_download_url"] as? String, link.hasPrefix(downloadBase),
                  let url = URL(string: link),
                  let bytes = asset["size"] as? Int, bytes > 0, bytes <= Self.maxBytes,
                  let digest = (asset["digest"] as? String)?.lowercased(),
                  let hash = digest.wholeMatch(of: /sha256:([0-9a-f]{64})/)
            else { continue }
            self.version = String(match.1)
            self.build = build
            self.download = url
            self.bytes = bytes
            self.sha256 = String(hash.1)
            return
        }
        return nil
    }

    /// "Glance 0.4", or "Glance 0.3 (35)" when only the build number changes.
    func title(currentVersion: String) -> String {
        version == currentVersion ? "Glance \(version) (\(build))" : "Glance \(version)"
    }
}

enum UpdateError: Error, Equatable {
    /// Running from Descargas (macOS opens it from a hidden read-only copy) or from a folder without permission.
    case notReplaceable
    case download
    case damaged
    case needsNewerMacOS
    case replace

    var message: String {
        switch self {
        case .notReplaceable: tr("Mueve Glance a la carpeta Aplicaciones y ábrela desde ahí para poder actualizarla.",
                                 "Move Glance to the Applications folder and open it from there to update it.")
        case .download: tr("No se ha podido descargar. Inténtalo de nuevo.", "Couldn't download it. Try again.")
        case .damaged: tr("La descarga no es válida y no se ha instalado.", "The download isn't valid and wasn't installed.")
        case .needsNewerMacOS: tr("Esta versión necesita un macOS más reciente.", "This version needs a newer macOS.")
        case .replace: tr("No se ha podido sustituir la app. Sigues con la versión anterior.",
                          "Couldn't replace the app. You still have the previous version.")
        }
    }
}
