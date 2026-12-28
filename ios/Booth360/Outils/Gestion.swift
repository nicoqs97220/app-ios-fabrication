import Foundation
import UIKit

/// Tout ce que la page du PC gère, lu sur le même serveur (galerie) : livres d'or, packs wedding
/// planners, commandes du site et avis clients. NicosS (15/12/2026) : « moi qui suis admin de tout,
/// je peux rien gérer si je suis pas assis devant mon ordinateur… un métier qui se fait en itinérance ».
/// Rien n'est gardé seulement sur l'iPhone : chaque création part tout de suite sur le serveur,
/// et la page du PC la voit à son tour.
@MainActor
final class Gestion: ObservableObject {
    static let partage = Gestion()

    struct Livre: Decodable, Identifiable, Equatable {
        let ev: String
        let cree: Double?
        let titre: String?
        let messages: Int?
        let premier: Double?
        let dernier: Double?
        let invites: String
        let maries: String
        var id: String { ev }
        var nomAffiche: String { (titre?.isEmpty == false ? titre! : nil) ?? ev }
        var utilise: Bool { (messages ?? 0) > 0 }
        var creeLe: Date? { cree.map { Date(timeIntervalSince1970: $0 / 1000) } }
        var dernierMessage: Date? { (dernier ?? 0) > 0 ? Date(timeIntervalSince1970: dernier! / 1000) : nil }
    }

    struct Pack: Decodable, Identifiable, Equatable {
        let id: String
        let nom: String
        let societe: String?
        let telephone: String?
        let email: String?
        let note: String?
        let formule: String
        let nombre: Int
        let video: Bool?
        let prix: String?
        let evenements: [String]
        let attributions: [String: String]?
        let cree_le: Double?
        let lien: String?
        var creeLe: Date? { cree_le.map { Date(timeIntervalSince1970: $0 / 1000) } }
    }

    struct Commande: Decodable, Identifiable, Equatable {
        struct Client: Decodable, Equatable {
            let nom: String?; let telephone: String?; let email: String?; let societe: String?
            let date: String?; let heure: String?; let lieu: String?; let type: String?
        }
        struct Ligne: Decodable, Equatable { let prestation: String?; let forfait: String?; let quantite: Int?; let prix: String? }
        let id: String
        let recue_le: Double?
        let via: String?
        let client: Client
        let lignes: [Ligne]
        let message: String?
        let total_estime: String?
        var recueLe: Date? { recue_le.map { Date(timeIntervalSince1970: $0 / 1000) } }
    }

    struct Avis: Decodable, Identifiable, Equatable {
        let note: Int
        let texte: String?
        let nom: String?
        let evenement: String?
        let origine: String?
        let accord_site: Bool?
        let date: Double?
        var id: String { "\(date ?? 0)-\(nom ?? "")-\(note)" }
        var le: Date? { date.map { Date(timeIntervalSince1970: $0 / 1000) } }
    }

    /// Formules du livre d'or (mêmes valeurs que la page du PC).
    enum Formule: String, CaseIterable, Identifiable {
        case essentiel, classique, premium
        var id: String { rawValue }
        var titre: String { ["essentiel": "Essentiel", "classique": "Classique", "premium": "Premium"][rawValue]! }
        var mois: Int { ["essentiel": 3, "classique": 12, "premium": 24][rawValue]! }
        var jours: Int { ["essentiel": 92, "classique": 365, "premium": 730][rawValue]! }
        var prixUnite: Int { ["essentiel": 39, "classique": 59, "premium": 69][rawValue]! }
        func prixPack(_ n: Int) -> Int {
            let g: [String: [Int: Int]] = ["essentiel": [5: 135, 10: 249, 20: 469],
                                           "classique": [5: 205, 10: 379, 20: 699],
                                           "premium": [5: 239, 10: 449, 20: 829]]
            return g[rawValue]?[n] ?? prixUnite * n
        }
    }

    @Published private(set) var livres: [Livre] = []
    @Published private(set) var packs: [Pack] = []
    @Published private(set) var commandes: [Commande] = []
    @Published private(set) var avis: [Avis] = []
    @Published private(set) var chargement = false
    @Published private(set) var erreur: String?
    @Published private(set) var misAJour: Date?

    private init() {}

    private var base: String? {
        guard let a = Galerie.adresse, let j = Galerie.jeton else { return nil }
        return "\(a)/ev/\(j.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? j)"
    }

    private static func erreur(_ m: String) -> NSError {
        NSError(domain: "Gestion", code: 1, userInfo: [NSLocalizedDescriptionKey: m])
    }

    private func lire<T: Decodable>(_ chemin: String, cle: String, _ type: T.Type) async throws -> T {
        guard let b = base, let url = URL(string: "\(b)/\(chemin)") else { throw Self.erreur("La liaison avec le serveur n'est pas réglée dans cette version de l'app.") }
        let (d, r) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Self.erreur("Le serveur a refusé la liste.") }
        let tout = try JSONSerialization.jsonObject(with: d) as? [String: Any]
        let partie = try JSONSerialization.data(withJSONObject: tout?[cle] ?? [])
        return try JSONDecoder().decode(T.self, from: partie)
    }

    /// Relit tout sur le serveur (ouverture de l'écran, tirer vers le bas, après une création).
    func actualiser() async {
        guard base != nil else { erreur = "Ce téléphone n'a pas encore reçu sa clé : ouvre l'app avec Internet."; return }
        chargement = true
        defer { chargement = false }
        var probleme: String?
        do { livres = try await lire("livres", cle: "livres", [Livre].self) } catch { probleme = error.localizedDescription }
        do { packs = try await lire("packs", cle: "packs", [Pack].self).sorted { ($0.cree_le ?? 0) > ($1.cree_le ?? 0) } } catch { probleme = probleme ?? error.localizedDescription }
        do { commandes = try await lire("commandes", cle: "commandes", [Commande].self).sorted { ($0.recue_le ?? 0) > ($1.recue_le ?? 0) } } catch { probleme = probleme ?? error.localizedDescription }
        do { avis = try await lire("avis", cle: "avis", [Avis].self).sorted { ($0.date ?? 0) > ($1.date ?? 0) } } catch { probleme = probleme ?? error.localizedDescription }
        erreur = probleme.map { "Pas tout à jour (réseau ?) : \($0)" }
        if probleme == nil { misAJour = Date() }
    }

    // MARK: - Création

    /// Référence au même format que le PC et l'iPhone : 360FWI-AAMMJJ-HHMM, jamais déjà prise.
    private func nouvelleReference(prises: inout Set<String>) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR"); f.dateFormat = "yyMMdd"
        let h = DateFormatter(); h.locale = Locale(identifier: "fr_FR"); h.dateFormat = "HHmm"
        let maintenant = Date()
        for i in 0..<1440 {
            let t = maintenant.addingTimeInterval(Double(i) * 60)
            let ref = "360FWI-\(f.string(from: t))-\(h.string(from: t))"
            if !prises.contains(ref) { prises.insert(ref); return ref }
        }
        let ref = "360FWI-\(f.string(from: maintenant))-\(Int(maintenant.timeIntervalSince1970) % 10000)"
        prises.insert(ref)
        return ref
    }

    private func referencesPrises() async -> Set<String> {
        var s = Set(livres.map(\.ev))
        for e in EvenementsEnLigne.partage.liste { s.insert(e.reference) }
        if let l = try? await lire("livres", cle: "livres", [Livre].self) { for x in l { s.insert(x.ev) } }
        return s
    }

    struct Liens: Decodable { let invites: String; let maries: String }

    private func deposerLivre(_ ref: String, corps: [String: Any]) async throws -> Liens {
        guard let b = base, let url = URL(string: "\(b)/\(ref)/livre") else { throw Self.erreur("Liaison avec le serveur pas réglée.") }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = "PUT"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.httpBody = try JSONSerialization.data(withJSONObject: corps)
        let (d, rep) = try await URLSession.shared.data(for: r)
        guard (rep as? HTTPURLResponse)?.statusCode == 200 else {
            let m = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["erreur"] as? String
            throw Self.erreur(m ?? "Le serveur a refusé le livre d'or.")
        }
        return try JSONDecoder().decode(Liens.self, from: d)
    }

    /// Nouveau livre d'or seul (sans séance photo / vidéo), comme sur la page du PC.
    func creerLivre(titre: String, formule: Formule, video: Bool, galerieInvites: Bool) async throws -> String {
        var prises = await referencesPrises()
        let ref = nouvelleReference(prises: &prises)
        _ = try await deposerLivre(ref, corps: ["actif": true, "titre": titre, "texte": "", "nom": titre, "pack": "",
                                                "formule": formule.rawValue, "galerie_invites": galerieInvites,
                                                "video": video, "duree_jours": formule.jours])
        await actualiser()
        return ref
    }

    /// Pack wedding planner : N livres d'or + la fiche à envoyer (mêmes règles que le PC).
    func creerPack(nom: String, societe: String, telephone: String, email: String, note: String,
                   formule: Formule, nombre: Int, video: Bool, progression: (Int) -> Void) async throws -> Pack {
        var prises = await referencesPrises()
        var refs: [String] = []
        let id = Self.idPack()
        let nomComplet = societe.isEmpty ? nom : "\(nom) (\(societe))"
        do {
            for i in 1...nombre {
                progression(i)
                let ref = nouvelleReference(prises: &prises)
                _ = try await deposerLivre(ref, corps: ["actif": true, "titre": "", "texte": "", "nom": "\(nomComplet) – livre d'or \(i)/\(nombre)",
                                                        "pack": nom, "formule": formule.rawValue, "galerie_invites": formule == .premium,
                                                        "video": video, "duree_jours": formule.jours])
                refs.append(ref)
            }
        } catch {
            if !refs.isEmpty { try? await deposerPackServeur(id: id, nom: nom, societe: societe, telephone: telephone, email: email, note: note, formule: formule, nombre: nombre, video: video, refs: refs) }
            await actualiser()
            throw Self.erreur("Arrêté après \(refs.count) QR (\(error.localizedDescription)).\(refs.isEmpty ? "" : " Le pack est quand même enregistré.")")
        }
        try await deposerPackServeur(id: id, nom: nom, societe: societe, telephone: telephone, email: email, note: note, formule: formule, nombre: nombre, video: video, refs: refs)
        await actualiser()
        guard let p = packs.first(where: { $0.id == id }) else { throw Self.erreur("Pack créé, mais la liste n'a pas pu être relue.") }
        return p
    }

    private func deposerPackServeur(id: String, nom: String, societe: String, telephone: String, email: String, note: String,
                                    formule: Formule, nombre: Int, video: Bool, refs: [String]) async throws {
        guard let b = base, let url = URL(string: "\(b)/packs/\(id)") else { throw Self.erreur("Liaison avec le serveur pas réglée.") }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = "PUT"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        let corps: [String: Any] = ["nom": nom, "societe": societe, "telephone": telephone, "email": email, "note": note,
                                    "formule": formule.rawValue, "nombre": nombre, "video": video,
                                    "prix": "\(formule.prixPack(nombre)) €", "evenements": refs, "attributions": [String: String](),
                                    "cree_le": Int(Date().timeIntervalSince1970 * 1000)]
        r.httpBody = try JSONSerialization.data(withJSONObject: corps)
        let (d, rep) = try await URLSession.shared.data(for: r)
        guard (rep as? HTTPURLResponse)?.statusCode == 200 else {
            let m = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["erreur"] as? String
            throw Self.erreur(m ?? "Le serveur a refusé le pack.")
        }
    }

    private static func idPack() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        let h = (0..<3).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        return "PACK-\(f.string(from: Date()))-\(h)"
    }

    /// Message à envoyer au wedding planner (même texte que la page du PC).
    static func messagePack(_ p: Pack) -> String {
        let f = Formule(rawValue: p.formule) ?? .premium
        return """
        Bonjour \(p.nom),

        Voici votre pack de \(p.nombre) livres d'or audio et vidéo 360 FWI, formule \(f.titre) (\(f.mois) mois).

        Votre fiche avec les \(p.nombre) QR codes, les liens privés des mariés et le mode d'emploi :
        \(p.lien ?? "")

        Chaque QR code n'a pas de date limite tant qu'il ne sert pas : la durée commence au premier message laissé par un invité.
        Montant du pack : \(p.prix ?? "\(f.prixPack(p.nombre)) €").

        Merci pour votre confiance, et à très vite !
        360 FWI · +596 696 96 89 84 · 360fwi972.com
        """
    }

    /// Lien de la galerie d'un événement (photos, vidéos et livre d'or : un seul QR par événement).
    static func lienGalerie(_ reference: String) -> String? {
        Galerie.adresse.map { "\($0)/g/\(reference)" }
    }
}
