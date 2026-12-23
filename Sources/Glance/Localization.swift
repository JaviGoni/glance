import Foundation

/// Spanish when the Mac's first preferred language is Spanish, English otherwise.
/// Two languages only, so pairs in code are simpler than .strings files in an SPM bundle.
enum L10n {
    static let isSpanish = (Locale.preferredLanguages.first ?? "en").hasPrefix("es")
    static let locale = Locale(identifier: isSpanish ? "es_ES" : "en_US")
}

/// "0.3", from the bundle's Info.plist; the one version shown in Acerca de and Novedades.
var appShortVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
}

/// "Glance 0.3 (23)", for Acerca de.
var appVersionText: String {
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    return "Glance \(appShortVersion) (\(build))"
}

/// `tr("Disponible", "Available")`
func tr(_ spanish: String, _ english: String) -> String {
    L10n.isSpanish ? spanish : english
}
