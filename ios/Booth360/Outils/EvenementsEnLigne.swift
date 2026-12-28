import Foundation

/// Tous les événements, de tous les iPhones et de la page du PC, gardés en ligne (jamais effacés) :
/// evenements/<référence>.booth360.json, le même fichier que la page du PC (réglages + cadre + musique),
/// avec en plus le journal et la date de clôture.
/// - Chaque création, modification, copie, import ou clôture sur cet iPhone part toute seule
///   (plus tard s'il n'y a pas de réseau : rien n'est perdu).
/// - À l'ouverture de l'app, la liste est relue : on peut reprendre ou dupliquer un événement fait ailleurs.
final class EvenementsEnLigne: ObservableObject {
    static let partage = EvenementsEnLigne()

    struct Resume: Codable, Identifiable, Equatable {
        let reference: String
        var nom: String?
        var date: String?
        var creeLe: String?
        var modifieLe: String?
        var clotureLe: String?
        var cloturePar: String?
        var origine: String?

        var id: String { reference }

        enum CodingKeys: String, CodingKey {
            case reference, nom, date, origine
            case creeLe = "cree_le"
            case modifieLe = "modifie_le"
            case clotureLe = "cloture_le"
            case cloturePar = "cloture_par"
        }

        var dateTexte: String {
            guard let d = date.flatMap({ Evenement.formatDate.date(from: $0) }) else { return "sans date" }
            return Evenement.formatAffichage.string(from: d)
        }
    }

    @Published private(set) var liste: [Resume] = []
    @Published private(set) var chargement = false
    @Published private(set) var erreur: String?

    private weak var bibliotheque: Bibliotheque?
    private var envoiEnCours = false
    private var derniereLecture: Date?

    /// Fichiers repères dans le dossier de l'événement (cachés dans l'app Fichiers).
    private static let nomAttente = ".a-mettre-en-ligne"
    private static let nomFait = ".mis-en-ligne"

    private init() {}

    func demarrer(bibliotheque: Bibliotheque) {
        self.bibliotheque = bibliotheque
        actualiser()
    }

    // MARK: - Envoi des événements de cet iPhone

    /// À appeler après chaque changement : l'événement sera remis en ligne dès que possible.
    func aSauvegarder(_ e: EvenementLocal) {
        try? UUID().uuidString.write(to: e.dossier.appendingPathComponent(Self.nomAttente), atomically: true, encoding: .utf8)
        relancer()
    }

    /// Vrai tant que la dernière version de l'événement n'est pas en ligne.
    static func enAttente(_ e: EvenementLocal) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: e.dossier.appendingPathComponent(nomAttente).path)
            || !fm.fileExists(atPath: e.dossier.appendingPathComponent(nomFait).path)
    }

    /// Envoie tous les événements de l'iPhone qui ne sont pas à jour en ligne.
    func relancer() {
        DispatchQueue.main.async { [self] in
            guard Galerie.prete, !envoiEnCours, let b = bibliotheque else { return }
            let aFaire = b.evenements.filter { Self.enAttente($0) && $0.reglages.reference != nil }
            guard !aFaire.isEmpty else { return }
            envoiEnCours = true
            Task {
                var toutBon = true
                for e in aFaire {
                    do { try await Self.envoyer(e) } catch { toutBon = false; break }   // plus de réseau : on réessaiera
                }
                await MainActor.run {
                    self.envoiEnCours = false
                    if toutBon {
                        // Un changement arrivé pendant l'envoi repart tout de suite.
                        if self.bibliotheque?.evenements.contains(where: { Self.enAttente($0) && $0.reglages.reference != nil }) == true {
                            self.relancer()
                        } else {
                            self.actualiser(relancerApres: false)
                        }
                    }
                }
            }
        }
    }

    private static func envoyer(_ e: EvenementLocal) async throws {
        guard let adresse = Galerie.adresse, let jeton = Galerie.jeton, let ref = e.reglages.reference,
              let url = URL(string: "\(adresse)/ev/\(jeton)/\(ref)") else { throw erreur("Galerie pas réglée.") }
        let attente = e.dossier.appendingPathComponent(nomAttente)
        let version = try? String(contentsOf: attente, encoding: .utf8)
        // On relit l'événement sur le disque : c'est sa dernière version qui part.
        var courant = e
        if let d = try? Data(contentsOf: e.fichierJSON), let r = try? JSONDecoder().decode(Evenement.self, from: d) {
            courant.reglages = r
        }
        let (contenu, resume) = try fichier(de: courant)
        var req = URLRequest(url: url, timeoutInterval: 300)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(resume, forHTTPHeaderField: "X-Resume")
        let (donnees, reponse) = try await URLSession.shared.upload(for: req, from: contenu)
        guard let http = reponse as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (reponse as? HTTPURLResponse)?.statusCode ?? 0
            throw erreur("Sauvegarde en ligne refusée (\(code)). \(String(data: donnees, encoding: .utf8) ?? "")")
        }
        try? ISO8601DateFormatter().string(from: Date()).write(to: e.dossier.appendingPathComponent(nomFait), atomically: true, encoding: .utf8)
        if (try? String(contentsOf: attente, encoding: .utf8)) == version {
            try? FileManager.default.removeItem(at: attente)
        }
    }

    /// Le fichier .booth360.json complet (comme celui de la page du PC) et son résumé pour la liste.
    static func fichier(de e: EvenementLocal) throws -> (Data, String) {
        let base = try JSONEncoder().encode(e.reglages)
        var j = (try JSONSerialization.jsonObject(with: base)) as? [String: Any] ?? [:]
        if let u = e.urlCadre, let d = try? Data(contentsOf: u) {
            j["cadre_base64"] = d.base64EncodedString()
            j["cadre_nom"] = u.lastPathComponent
        }
        var parType: [String: String] = [:]
        for (t, nom) in e.reglages.cadres ?? [:] {
            if let d = try? Data(contentsOf: e.dossier.appendingPathComponent(nom)) { parType[t] = d.base64EncodedString() }
        }
        if !parType.isEmpty { j["cadres_base64"] = parType }
        if let u = e.urlFondPhoto, let d = try? Data(contentsOf: u) { j["fond_photo_base64"] = d.base64EncodedString() }
        if let u = e.retouchePhoto.image, let d = try? Data(contentsOf: u) { j["fond_derriere_base64"] = d.base64EncodedString() }
        if let u = e.urlMusique, let d = try? Data(contentsOf: u) {
            j["musique_base64"] = d.base64EncodedString()
            j["musique_nom"] = u.lastPathComponent
        }
        let iso = ISO8601DateFormatter()
        let maintenant = iso.string(from: Date())
        let info = Cloture.info(e.dossier)
        let cloture = info.map { iso.string(from: $0.date) }
        j["journal"] = (try? String(contentsOf: Journal.fichier(e.dossier), encoding: .utf8)) ?? ""
        j["modifie_le"] = maintenant
        j["origine"] = "iPhone"
        if let cloture { j["cloture_le"] = cloture }
        if let par = info?.par { j["cloture_par"] = par }

        var r: [String: Any] = ["nom": e.reglages.nom, "modifie_le": maintenant, "origine": "iPhone"]
        if let d = e.reglages.date { r["date"] = d }
        if let c = e.reglages.creeLe { r["cree_le"] = c }
        if let cloture { r["cloture_le"] = cloture }
        if let par = info?.par { r["cloture_par"] = par }
        let texte = String(data: try JSONSerialization.data(withJSONObject: r), encoding: .utf8) ?? "{}"
        let resume = texte.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return (try JSONSerialization.data(withJSONObject: j), resume)
    }

    // MARK: - Liste de tous les événements en ligne

    /// Relit la liste si elle date de plus de 2 minutes (ouverture d'un événement, fin de séance) :
    /// une clôture faite sur le PC arrive ainsi même si l'app reste ouverte toute la soirée.
    func actualiserSiAncien() {
        if let d = derniereLecture, Date().timeIntervalSince(d) < 120 { return }
        actualiser()
    }

    /// Clôtures faites sur le PC : envoi des dernières vidéos, vérification, puis effacement.
    func verifierClotures() {
        DispatchQueue.main.async {
            guard let b = self.bibliotheque else { return }
            SuiviCloture.partage.lancer(b.evenements)
        }
    }

    /// Ferme ici les événements clôturés ailleurs (PC ou autre téléphone) ; les vidéos pas encore
    /// envoyées continuent de partir. Clôture du PC : SuiviCloture vérifie puis efface.
    private func appliquerClotures(_ l: [Resume]) {
        guard let b = bibliotheque else { return }
        let fermes = Dictionary(l.filter { $0.clotureLe != nil }.map { ($0.reference, $0) }, uniquingKeysWith: { a, _ in a })
        for e in b.evenements {
            guard let ref = e.reglages.reference, let r = fermes[ref], let quand = r.clotureLe,
                  Cloture.info(e.dossier) == nil else { continue }
            Cloture.marquer(e.dossier, dateEnLigne: quand, par: r.cloturePar)
            let ou = r.cloturePar == "PC" ? "le PC" : "un autre téléphone"
            Journal.ajouter(e.dossier, "Événement clôturé depuis \(ou) : plus de nouvelles prises ici")
        }
    }

    /// Relit la liste en ligne (ouverture de l'app, retour dans l'app, tirer vers le bas).
    func actualiser(relancerApres: Bool = true) {
        guard let adresse = Galerie.adresse, let jeton = Galerie.jeton, let url = URL(string: "\(adresse)/ev/\(jeton)") else { return }
        DispatchQueue.main.async { self.chargement = true }
        Task {
            do {
                let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
                let (d, reponse) = try await URLSession.shared.data(for: req)
                guard (reponse as? HTTPURLResponse)?.statusCode == 200 else { throw Self.erreur("Liste refusée.") }
                struct Liste: Decodable { let evenements: [Resume] }
                let l = try JSONDecoder().decode(Liste.self, from: d).evenements
                await MainActor.run {
                    self.derniereLecture = Date()
                    self.appliquerClotures(l)   // avant la liste : les écrans se mettent à jour en la recevant
                    self.liste = l.sorted { ($0.creeLe ?? $0.modifieLe ?? "") > ($1.creeLe ?? $1.modifieLe ?? "") }
                    self.erreur = nil
                    self.chargement = false
                    self.verifierClotures()
                }
            } catch {
                await MainActor.run {
                    self.erreur = "Pas de réseau : la liste de tes autres événements n'est pas à jour."
                    self.chargement = false
                }
            }
            if relancerApres { relancer() }
        }
    }

    /// Télécharge le fichier complet d'un événement en ligne (dossier temporaire).
    static func telecharger(_ reference: String) async throws -> URL {
        guard let adresse = Galerie.adresse, let jeton = Galerie.jeton,
              let url = URL(string: "\(adresse)/ev/\(jeton)/\(reference)") else { throw erreur("Galerie pas réglée.") }
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        let (d, reponse) = try await URLSession.shared.data(for: req)
        guard (reponse as? HTTPURLResponse)?.statusCode == 200 else { throw erreur("Événement introuvable en ligne.") }
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("en-ligne", isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let f = dossier.appendingPathComponent("\(reference).booth360.json")
        try d.write(to: f, options: .atomic)
        return f
    }

    private static func erreur(_ m: String) -> NSError {
        NSError(domain: "Booth360", code: 2, userInfo: [NSLocalizedDescriptionKey: m])
    }
}
