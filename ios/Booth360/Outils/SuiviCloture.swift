import AVFoundation
import Foundation

/// Séances et écrans de résultat ouverts : tant qu'il y en a, on n'efface rien tout seul.
enum Occupation {
    private static let verrou = NSLock()
    private static var n = 0
    static func prendre() { verrou.lock(); n += 1; verrou.unlock() }
    static func rendre() { verrou.lock(); n = max(0, n - 1); verrou.unlock() }
    static var libre: Bool { verrou.lock(); defer { verrou.unlock() }; return n == 0 }
}

/// Événement clôturé sur le PC (demande de NicosS, 19/12/2026) : ce téléphone envoie ses dernières vidéos,
/// vérifie une par une qu'elles sont en ligne avec la même taille, puis les efface tout seul.
/// Vidéos déjà supprimées du téléphone : rien à envoyer, c'est fini. Le résultat part au PC.
@MainActor
final class SuiviCloture: ObservableObject {
    static let partage = SuiviCloture()

    struct Etat: Codable, Equatable {
        var etat: String          // « envoi », « clients » ou « fait »
        var total = 0             // vidéos et photos de ce téléphone
        var restantes = 0         // pas encore vérifiées en ligne
        var clients = 0           // envois WhatsApp, mail ou SMS pas confirmés
        var gardees = 0           // prises brutes jamais montées, gardées sur le téléphone
    }

    private struct Trace: Codable {
        var etat: Etat
        var envoye: Bool
    }

    /// Change à chaque passage : l'écran de l'événement se remet à jour.
    @Published private(set) var version = 0
    private var enCours = false
    private var relancePrevue = false
    private var relances = 0

    private init() {}

    private static func fichier(_ dossier: URL) -> URL { dossier.appendingPathComponent(".suivi-cloture.json") }
    private static func lire(_ dossier: URL) -> Trace? {
        guard let d = try? Data(contentsOf: fichier(dossier)) else { return nil }
        return try? JSONDecoder().decode(Trace.self, from: d)
    }
    private static func ecrire(_ t: Trace, _ dossier: URL) {
        try? JSONEncoder().encode(t).write(to: fichier(dossier), options: .atomic)
    }

    private static func aFaire(_ e: EvenementLocal) -> Bool {
        guard Cloture.info(e.dossier)?.par == "PC" else { return false }
        guard let t = lire(e.dossier) else { return true }
        return t.etat.etat != "fait" || !t.envoye
    }

    /// Un envoi client à confirmer attend l'hôtesse, pas le réseau : on ne réessaie pas tout seul.
    private static func aReessayer(_ e: EvenementLocal) -> Bool {
        aFaire(e) && !(lire(e.dossier)?.etat.etat == "clients" && lire(e.dossier)?.envoye == true)
    }

    /// Reprend tout ce qui n'est pas terminé. Sans risque à appeler souvent.
    func lancer(_ evenements: [EvenementLocal]) {
        relances = 0
        passer(evenements)
    }

    private func passer(_ evenements: [EvenementLocal]) {
        guard Galerie.prete, !enCours else { return }
        let liste = evenements.filter { Self.aFaire($0) }
        guard !liste.isEmpty else { return }
        enCours = true
        Task {
            for e in liste { await traiter(e) }
            enCours = false
            version += 1
            // Pas fini (envoi raté, séance en cours…) : nouvel essai dans 2 minutes, 10 fois au plus.
            guard liste.contains(where: { Self.aReessayer($0) }), !relancePrevue, relances < 10 else { return }
            relancePrevue = true
            relances += 1
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            relancePrevue = false
            passer(evenements)
        }
    }

    private func traiter(_ e: EvenementLocal) async {
        var trace = Self.lire(e.dossier)
        if trace?.etat.etat != "fait" {
            guard let nouvel = await Self.verifierEtEffacer(e) else { return }
            if trace?.etat != nouvel {
                let t = Trace(etat: nouvel, envoye: false)
                Self.ecrire(t, e.dossier)
                trace = t
            }
        }
        guard var t = trace, !t.envoye else { return }
        if await Self.prevenirLePC(e, t.etat) {
            t.envoye = true
            Self.ecrire(t, e.dossier)
        }
    }

    /// Envoie, vérifie, efface. nil : pas maintenant (séance ou vidéo ouverte).
    static func verifierEtEffacer(_ e: EvenementLocal) async -> Etat? {
        guard Occupation.libre else { return nil }
        let videos = sorties(e)
        let total = videos.count
        if total > 0 {
            if videos.contains(where: { !Galerie.estEnvoyee($0) }) {
                _ = await EnvoisEnAttente.partage.envoyerTout(evenement: e.dossier) { _, _ in }
            }
            let nonEnvoyees = videos.filter { !Galerie.estEnvoyee($0) }.count
            if nonEnvoyees > 0 { return Etat(etat: "envoi", total: total, restantes: nonEnvoyees) }
            guard let manquantes = await absentes(videos, e) else {
                return Etat(etat: "envoi", total: total, restantes: total)
            }
            if !manquantes.isEmpty {
                // Notée envoyée, mais absente ou incomplète en ligne : on la renvoie, puis on revérifie.
                for v in manquantes {
                    try? FileManager.default.removeItem(at: v.deletingPathExtension().appendingPathExtension("galerie.json"))
                }
                _ = await EnvoisEnAttente.partage.envoyerTout(evenement: e.dossier) { _, _ in }
                let encore = await absentes(videos, e) ?? manquantes
                if !encore.isEmpty { return Etat(etat: "envoi", total: total, restantes: encore.count) }
            }
        }
        let clients = EnvoisClients.restants(e.dossier).count
        if clients > 0 { return Etat(etat: "clients", total: total, clients: clients) }
        let gardees = await prisesJamaisMontees(e)
        // Rien n'a bougé depuis la vérification, et personne n'utilise ces vidéos.
        guard Occupation.libre, Set(sorties(e)) == Set(videos) else { return nil }
        try? FileManager.default.removeItem(at: EnvoisClients.fichier(e.dossier))
        Cloture.effacerVideos(e, garder: gardees)
        if !gardees.isEmpty {
            Journal.ajouter(e.dossier, "\(gardees.count) prise(s) brute(s) jamais montée(s) : gardée(s) sur l'iPhone")
        }
        return Etat(etat: "fait", total: total, gardees: gardees.count)
    }

    /// Photos et vidéos montées, sans les fichiers vides (montage coupé : rien à perdre).
    private static func sorties(_ e: EvenementLocal) -> [URL] {
        let tout = (try? FileManager.default.contentsOfDirectory(at: e.dossierSorties, includingPropertiesForKeys: nil)) ?? []
        return tout.filter { TypeSeance.estSortie($0) && taille($0) > 0 }
    }

    private static func taille(_ u: URL) -> Int {
        let a = try? FileManager.default.attributesOfItem(atPath: u.path)
        return (a?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// Vidéos absentes de la galerie ou d'une autre taille ; nil si la galerie ne répond pas.
    private static func absentes(_ videos: [URL], _ e: EvenementLocal) async -> [URL]? {
        guard let enLigne = try? await Galerie.taillesEnLigne(evenement: e.dossier) else { return nil }
        return videos.filter { enLigne[Galerie.nomEnLigne($0)] != taille($0) }
    }

    private static func moment(_ u: URL) -> String? {
        let nom = u.lastPathComponent
        guard let r = nom.range(of: "[0-9]{8}-[0-9]{6}", options: .regularExpression) else { return nil }
        return String(nom[r])
    }

    /// Prises brutes sans vidéo montée lisible (montage raté) : c'est la seule copie, on ne l'efface pas.
    private static func prisesJamaisMontees(_ e: EvenementLocal) async -> [URL] {
        let fm = FileManager.default
        struct Prise { let url: URL; let moment: String; let photo: Bool }
        let brutes = (try? fm.contentsOfDirectory(at: e.dossierPrises, includingPropertiesForKeys: nil)) ?? []
        var prises: [Prise] = []
        for u in brutes where taille(u) > 0 {
            if let m = moment(u) { prises.append(Prise(url: u, moment: m, photo: u.pathExtension.lowercased() == "jpg")) }
        }
        prises.sort { $0.moment < $1.moment }
        guard !prises.isEmpty else { return [] }

        let retirees = (try? fm.contentsOfDirectory(at: e.dossier.appendingPathComponent("retirees"), includingPropertiesForKeys: nil)) ?? []
        var montees: [String] = []
        for u in sorties(e) + retirees.filter({ TypeSeance.estSortie($0) && taille($0) > 0 }) {
            if !TypeSeance.estImage(u) {
                let lisible = (try? await AVURLAsset(url: u).load(.isPlayable)) ?? false
                if !lisible { continue }
            }
            if let m = moment(u) { montees.append(m) }
        }

        var gardees: [URL] = []
        for (i, p) in prises.enumerated() {
            // La vidéo montée porte une heure comprise entre cette prise et la suivante
            // (les photos d'une même bandelette se suivent : on regarde après la dernière).
            let suivante = prises.dropFirst(i + 1).first { !(p.photo && $0.photo) }?.moment
            let montee = montees.contains { m in
                guard m >= p.moment else { return false }
                if let s = suivante { return m < s }
                return true
            }
            if !montee { gardees.append(p.url) }
        }
        return gardees
    }

    // MARK: - Retour au PC

    private static var appareil: String {
        let d = UserDefaults.standard
        if let a = d.string(forKey: "cloture.appareil") { return a }
        let a = String(UUID().uuidString.lowercased().prefix(8))
        d.set(a, forKey: "cloture.appareil")
        return a
    }

    private struct Corps: Encodable {
        let nom: String
        let etat: String
        let total: Int
        let restantes: Int
        let clients: Int
        let gardees: Int
    }

    private static func prevenirLePC(_ e: EvenementLocal, _ etat: Etat) async -> Bool {
        guard let adresse = Galerie.adresse, let jeton = Galerie.jeton, let ref = e.reglages.reference,
              let url = URL(string: "\(adresse)/ev/\(jeton)/clotures/\(ref)/\(appareil)") else { return false }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = "PUT"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONEncoder().encode(Corps(nom: Acces.partage.nom ?? "", etat: etat.etat, total: etat.total,
                                                     restantes: etat.restantes, clients: etat.clients, gardees: etat.gardees))
        guard let rep = try? await URLSession.shared.data(for: r).1 else { return false }
        return (rep as? HTTPURLResponse)?.statusCode == 200
    }
}
