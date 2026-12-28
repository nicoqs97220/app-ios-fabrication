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
    /// Début des références d'événement. Le serveur n'accepte d'un client que ses propres événements : MPP-<identifiant>-…
    static var prefixe: String {
        guard client, let id = UserDefaults.standard.string(forKey: cleIdentifiant) else { return client ? "MPP-" : "360FWI-" }
        return "MPP-\(id)-"
    }

    /// Réglages communs à toutes les apps clientes, donnés par NicosS sur sa page.
    struct Reglages: Codable, Equatable {
        var photo = true, boomerang = true, gif = true, filtres = true, impression = true
        var photos_max = 0, message = ""
    }
    static var reglages: Reglages {
        guard client, let d = UserDefaults.standard.data(forKey: "client.reglages") else { return Reglages() }
        return (try? JSONDecoder().decode(Reglages.self, from: d)) ?? Reglages()
    }
    static func autorise(_ t: TypeSeance) -> Bool {
        guard client else { return true }
        let r = reglages
        switch t { case .photo: return r.photo; case .boomerang: return r.boomerang; case .gif: return r.gif; case .video360: return false }
    }

    static var types: [TypeSeance] { TypeSeance.allCases.filter(autorise) }
    static var typeDepart: TypeSeance { client ? (types.first ?? .photo) : .video360 }
    static let sources: [SourcePrise] = client ? [.iphone, .photo] : SourcePrise.allCases

    /// Version client : les séances demandent une durée en cours. Rempli par ClientApp.
    @MainActor static var ouvert: () -> Bool = { true }
    @MainActor static var ecranAcces: () -> AnyView = { AnyView(EmptyView()) }
}
