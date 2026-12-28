import SwiftUI

/// Deux apps, un seul code : « 360 FWI App » (NicosS et ses hôtesses) et « Mon Photobooth Perso » (vendue aux clients,
/// cible MonPhotobooth, drapeau CLIENT).
enum Marque {
    #if CLIENT
    static let client = true
    static let app = "Mon Photobooth Perso"
    static let signature = "Mon Photobooth Perso, by 360 FWI"
    #else
    static let client = false
    static let app = "360 FWI App"
    static let signature = "360 FWI"
    #endif

    static let cleIdentifiant = "client.identifiant"
    /// Début des références d'événement. Le serveur n'accepte d'un client que ses propres fêtes : MPP-<identifiant>-…
    static var prefixe: String {
        guard client, let id = UserDefaults.standard.string(forKey: cleIdentifiant) else { return client ? "MPP-" : "360FWI-" }
        return "MPP-\(id)-"
    }

    static let types: [TypeSeance] = client ? [.photo, .boomerang, .gif] : TypeSeance.allCases
    static let typeDepart: TypeSeance = client ? .photo : .video360
    static let sources: [SourcePrise] = client ? [.iphone, .photo] : SourcePrise.allCases

    /// Version client : les séances demandent une durée en cours. Rempli par ClientApp.
    @MainActor static var ouvert: () -> Bool = { true }
    @MainActor static var ecranAcces: () -> AnyView = { AnyView(EmptyView()) }
}
