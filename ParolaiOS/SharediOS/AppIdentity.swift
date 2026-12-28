import Foundation

/// What differs between Parola and Parola Dev, for the app and its extensions alike.
enum AppIdentity {
    static let group = value("ParolaAppGroupName") ?? "group.app.parola.shared"
    static let urlScheme = value("ParolaURLScheme") ?? "parola"

    private static func value(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}
