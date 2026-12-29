import Foundation
import CoreImage.CIFilterBuiltins
import UIKit
import Network

/// Galerie en ligne (Worker Cloudflare + Backblaze B2, vidéos effacées après 30 jours).
/// L'adresse est ajoutée dans Info.plist sur le PC par outils/preparer-ipa.py. Aucune clé n'est dans l'app :
/// ce téléphone reçoit la sienne du serveur à la connexion (voir Acces).
enum Galerie {
    struct Liens: Codable, Equatable {
        let video: String
        let galerie: String
    }

    static var adresse: String? { valeur("GalerieURL") } // clair
    private static let cleJeton = "acces.cle" // clair
    /// Clé de CE téléphone, donnée par le serveur (nil : pas encore reçue, ou coupée depuis le PC).
    static var jeton: String? { UserDefaults.standard.string(forKey: cleJeton) }
    static func garderJeton(_ cle: String) { UserDefaults.standard.set(cle, forKey: cleJeton) }
    static func oublierJeton() { UserDefaults.standard.removeObject(forKey: cleJeton) }
    /// L'app connaît l'adresse de la galerie : liens et QR possibles, même hors connexion.
    static var configuree: Bool { adresse != nil }
    /// Peut aussi envoyer et relire.
    static var prete: Bool { adresse != nil && jeton != nil }
    static let sansCle = "Ce téléphone n'a pas encore reçu sa clé : ouvre l'app avec Internet, l'envoi repart tout seul."

    private static func valeur(_ cle: String) -> String? {
        guard let v = Bundle.main.object(forInfoDictionaryKey: cle) as? String,
              !v.trimmingCharacters(in: .whitespaces).isEmpty, !v.hasPrefix("$(") else { return nil } // clair
        return v
    }

    /// Dossier de l'événement : …/<événement>/sorties/<vidéo>.mp4
    static func dossierEvenement(_ video: URL) -> URL {
        video.deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func fichierLiens(_ video: URL) -> URL {
        video.deletingPathExtension().appendingPathExtension("galerie.json")
    }

    /// Liens déjà obtenus pour cette vidéo (pas de second envoi).
    static func liensConnus(_ video: URL) -> Liens? {
        guard let d = try? Data(contentsOf: fichierLiens(video)) else { return nil }
        return try? JSONDecoder().decode(Liens.self, from: d)
    }

    /// Identifiant de la galerie de l'événement : nom lisible + suffixe au hasard,
    /// pour qu'on ne devine pas la galerie d'un autre événement.
    static func identifiant(evenement dossier: URL) -> String {
        let f = dossier.appendingPathComponent("galerie-id.txt")
        if let s = try? String(contentsOf: f, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        let base = propre(dossier.lastPathComponent, max: 48)
        let hasard = String((0..<6).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
        let id = (base.isEmpty ? "evenement" : base) + "-" + hasard
        try? id.write(to: f, atomically: true, encoding: .utf8)
        return id
    }

    static func propre(_ s: String, max: Int) -> String {
        let simple = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        var r = ""
        for c in simple.unicodeScalars {
            if CharacterSet.alphanumerics.contains(c) && c.isASCII { r.unicodeScalars.append(c) }
            else if !r.hasSuffix("-") { r += "-" }
        }
        return String(r.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(max))
    }

    static func nomEvenement(_ dossier: URL) -> String {
        if let d = try? Data(contentsOf: dossier.appendingPathComponent("evenement.json")),
           let e = try? JSONDecoder().decode(Evenement.self, from: d) {
            return e.nom
        }
        return dossier.lastPathComponent
    }

    /// Nom dans la galerie : .mp4 pour les vidéos, .jpg pour les photos, .gif pour les GIF.
    static func nomEnLigne(_ video: URL) -> String {
        let n = propre(video.deletingPathExtension().lastPathComponent, max: 100)
        return (n.isEmpty ? "fichier" : n) + "." + extensionEnLigne(video)
    }

    static func extensionEnLigne(_ f: URL) -> String {
        switch f.pathExtension.lowercased() {
        case "jpeg", "jpg": return "jpg"
        case "gif": return "gif"
        default: return "mp4"
        }
    }

    static func typeMime(_ f: URL) -> String {
        switch extensionEnLigne(f) {
        case "jpg": return "image/jpeg"
        case "gif": return "image/gif"
        default: return "video/mp4"
        }
    }

    /// Liens de la vidéo, connus avant même l'envoi (le QR marche hors connexion).
    static func liensPrevus(_ video: URL) -> Liens? {
        if let l = liensConnus(video) { return l }
        guard let adresse else { return nil }
        let id = identifiant(evenement: dossierEvenement(video))
        return Liens(video: "\(adresse)/v/\(id)/\(nomEnLigne(video))", galerie: "\(adresse)/g/\(id)")
    }

    static func lienGalerie(evenement dossier: URL) -> String? {
        guard let adresse else { return nil }
        return "\(adresse)/g/\(identifiant(evenement: dossier))"
    }

    static func estEnvoyee(_ video: URL) -> Bool { liensConnus(video) != nil }

    /// Retire une photo ou une vidéo de la galerie du client (elle reste dans notre stockage),
    /// puis la range dans <événement>/retirees sur l'iPhone : plus dans la liste ni dans la file d'envoi.
    static func retirer(_ video: URL) async throws {
        let dossier = dossierEvenement(video)
        if estEnvoyee(video) {
            guard let adresse else { throw erreur("La galerie en ligne n'est pas réglée dans cette version de l'app.") }
            guard let jeton else { throw erreur(sansCle) }
            let id = identifiant(evenement: dossier)
            guard let url = URL(string: "\(adresse)/ev/\(jeton)/retirer/\(id)/\(nomEnLigne(video))") else { throw erreur("Adresse de galerie invalide.") }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.httpMethod = "POST"
            let r: URLResponse
            do { r = try await URLSession.shared.data(for: req).1 } catch {
                throw erreur("Pas de réseau : la vidéo n'a pas pu être retirée de la galerie. Réessaie avec du réseau.")
            }
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw erreur("La galerie n'a pas pu retirer la vidéo. Réessaie.") }
        }
        let fm = FileManager.default
        let rangement = dossier.appendingPathComponent("retirees", isDirectory: true)
        try? fm.createDirectory(at: rangement, withIntermediateDirectories: true)
        let base = video.deletingPathExtension()
        var fichiers = [video, base.appendingPathExtension("galerie.json")]
        if !TypeSeance.estImage(video) { fichiers.append(base.appendingPathExtension("jpg")) }
        for f in fichiers where fm.fileExists(atPath: f.path) {
            let dest = rangement.appendingPathComponent(f.lastPathComponent)
            try? fm.removeItem(at: dest)
            try? fm.moveItem(at: f, to: dest)
        }
        Journal.ajouter(dossier, "\(video.lastPathComponent) supprimé de la galerie (gardé dans le stockage, rangé dans « retirees »)")
        await MainActor.run { EnvoisEnAttente.partage.majCompte() }
    }

    /// Vérifie en ligne quelles vidéos de l'événement sont vraiment dans la galerie.
    static func fichiersEnLigne(evenement dossier: URL) async throws -> Set<String> {
        Set(try await taillesEnLigne(evenement: dossier).keys)
    }

    /// Nom et taille (en octets) de chaque fichier de la galerie, retirés compris.
    static func taillesEnLigne(evenement dossier: URL) async throws -> [String: Int] {
        guard let adresse, let url = URL(string: "\(adresse)/l/\(identifiant(evenement: dossier))") else {
            throw erreur("La galerie en ligne n'est pas réglée dans cette version de l'app.")
        }
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (d, r) = try await URLSession.shared.data(for: req)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw erreur("La galerie ne répond pas.") }
        struct Liste: Decodable { let tailles: [String: Int] }
        return try JSONDecoder().decode(Liste.self, from: d).tailles
    }

    /// Fichiers visibles dans la galerie (sans ceux qui ont été retirés).
    static func visibles(evenement dossier: URL) async throws -> [String] {
        guard let adresse, let url = URL(string: "\(adresse)/l/\(identifiant(evenement: dossier))?visibles=1") else {
            throw erreur("La galerie en ligne n'est pas réglée dans cette version de l'app.")
        }
        let (d, r) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw erreur("La galerie ne répond pas.") }
        struct Liste: Decodable { let visibles: [String] }
        return try JSONDecoder().decode(Liste.self, from: d).visibles
    }

    /// Copie un fichier de la galerie dans un dossier de l'appareil.
    static func telecharger(_ nom: String, evenement dossier: URL, dans dest: URL) async throws {
        guard let adresse, !nom.contains("/"), !nom.hasPrefix("."),
              let url = URL(string: "\(adresse)/f/\(identifiant(evenement: dossier))/\(nom)") else { throw erreur("Adresse de galerie invalide.") }
        let (d, r) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 60))
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw erreur("La galerie ne répond pas.") }
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try d.write(to: dest.appendingPathComponent(nom), options: .atomic)
    }

    /// Page du diaporama, à ouvrir sur une télé ou un ordinateur.
    static func lienDiaporama(evenement dossier: URL) -> String? {
        adresse.map { "\($0)/d/\(identifiant(evenement: dossier))" }
    }

    private static let verrou = VerrouEnvoi()

    /// Envoie la vidéo et renvoie le lien de sa page et celui de la galerie.
    /// Un seul envoi à la fois (file d'attente, clôture, écran de fin) : jamais deux fois la même vidéo.
    static func envoyer(_ video: URL) async throws -> Liens {
        await verrou.prendre()
        do {
            let l = try await envoyerSeul(video)
            await verrou.rendre()
            return l
        } catch {
            await verrou.rendre()
            throw error
        }
    }

    private static func envoyerSeul(_ video: URL) async throws -> Liens {
        if let l = liensConnus(video) { return l }
        guard let adresse else { throw erreur("La galerie en ligne n'est pas réglée dans cette version de l'app.") }
        guard let jeton else { throw erreur(sansCle) }
        let dossier = dossierEvenement(video)
        let id = identifiant(evenement: dossier)
        let nomFichier = nomEnLigne(video)
        guard let url = URL(string: "\(adresse)/envoi/\(jeton)/\(id)/\(nomFichier)") else { throw erreur("Adresse de galerie invalide.") }
        var req = URLRequest(url: url, timeoutInterval: 300)
        req.httpMethod = "PUT"
        req.setValue(typeMime(video), forHTTPHeaderField: "Content-Type")
        let nom = nomEvenement(dossier).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        req.setValue(nom, forHTTPHeaderField: "X-Evenement-Nom")
        do {
            Mouchard.noteSiSeance("Envoi de \(nomFichier) commencé")
            let (donnees, reponse) = try await URLSession.shared.upload(for: req, fromFile: video)
            Mouchard.noteSiSeance("Envoi de \(nomFichier) fini")
            guard let http = reponse as? HTTPURLResponse else { throw erreur("Pas de réponse de la galerie.") }
            guard http.statusCode == 200 else {
                if http.statusCode == 401 || http.statusCode == 403 { Task { @MainActor in Acces.partage.cleRefusee() } }
                let texte = String(data: donnees, encoding: .utf8) ?? ""
                throw erreur("Envoi refusé (\(http.statusCode)). \(texte)")
            }
            let liens = try JSONDecoder().decode(Liens.self, from: donnees)
            try? JSONEncoder().encode(liens).write(to: fichierLiens(video))
            Journal.ajouter(dossier, "\(nomFichier) en ligne (galerie \(id))")
            return liens
        } catch {
            noterEchec(dossier, nomFichier, error)
            throw error
        }
    }

    /// Un échec par vidéo et par cause dans le journal (sans réseau, la file réessaie souvent).
    private static var echecsNotes = Set<String>()
    private static func noterEchec(_ dossier: URL, _ fichier: String, _ e: Error) {
        let cle = fichier + "|" + e.localizedDescription
        guard !echecsNotes.contains(cle) else { return }
        echecsNotes.insert(cle)
        Journal.ajouter(dossier, "Envoi raté de \(fichier) : \(e.localizedDescription) (nouvel essai au retour du réseau)")
    }

    private static func erreur(_ m: String) -> NSError {
        NSError(domain: "Galerie", code: 1, userInfo: [NSLocalizedDescriptionKey: m])
    }

    /// QR code net (agrandi sans lissage).
    private static let contexteQR = CIContext()
    private static let cacheQR = NSCache<NSString, UIImage>()
    static func qr(_ texte: String) -> UIImage? {
        if let c = cacheQR.object(forKey: texte as NSString) { return c }
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(texte.utf8)
        f.correctionLevel = "M"
        guard let sortie = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = contexteQR.createCGImage(sortie, from: sortie.extent) else { return nil }
        let image = UIImage(cgImage: cg)
        cacheQR.setObject(image, forKey: texte as NSString)
        return image
    }
}

/// File d'envoi : toute vidéo montée qui n'est pas encore en ligne part dès qu'il y a du réseau
/// (au lancement, après chaque montage, et à chaque retour de la connexion). Rien n'est perdu :
/// la vidéo reste sur l'iPhone tant qu'elle n'est pas confirmée en ligne.
final class EnvoisEnAttente: ObservableObject {
    static let partage = EnvoisEnAttente()

    @Published private(set) var enAttente = 0
    @Published private(set) var reseau = true
    @Published private(set) var enCours = false

    private var racines: [URL] = []
    private let moniteur = NWPathMonitor()

    private init() {
        moniteur.pathUpdateHandler = { [weak self] chemin in
            let ok = chemin.status == .satisfied
            DispatchQueue.main.async {
                self?.reseau = ok
                if ok {
                    // Première ouverture faite sans Internet : la clé est demandée dès que le réseau revient.
                    if !Galerie.prete { Task { @MainActor in Acces.partage.verifier() } }
                    self?.relancer()
                    EvenementsEnLigne.partage.relancer()
                    EvenementsEnLigne.partage.verifierClotures()
                }
            }
        }
        moniteur.start(queue: DispatchQueue(label: "booth360.reseau"))
    }

    /// Dossiers où sont rangés les événements (ceux de l'app et ceux déposés dans Documents).
    func demarrer(racines: [URL]) {
        self.racines = racines
        relancer()
    }

    /// Vidéos montées pas encore en ligne, pour un événement ou pour tous.
    func videosNonEnvoyees(dans dossierEvenement: URL? = nil) -> [URL] {
        let fm = FileManager.default
        let dossiers = dossierEvenement.map { [$0] }
            ?? racines.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] }
        var res: [URL] = []
        for d in dossiers {
            let sorties = d.appendingPathComponent("sorties", isDirectory: true)
            let videos = (try? fm.contentsOfDirectory(at: sorties, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            res += videos.filter { TypeSeance.estSortie($0) && !Galerie.estEnvoyee($0) }
        }
        return res.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func relancer() {
        guard Galerie.prete, !enCours, !racines.isEmpty else { majCompte(); return }
        enCours = true
        Task {
            // Une vidéo qui échoue ne bloque plus les suivantes (18/12/2026) : on passe à la suivante,
            // elle sera réessayée au prochain tour. Sans réseau du tout, on s'arrête.
            for v in videosNonEnvoyees() {
                if (try? await Galerie.envoyer(v)) == nil {
                    if !(await MainActor.run { self.reseau }) { break }
                    continue
                }
                await MainActor.run { self.majCompte() }
            }
            await MainActor.run {
                self.enCours = false
                self.majCompte()
            }
        }
    }

    /// Envoie tout ce qui manque pour un événement ; renvoie le nombre de vidéos restantes.
    func envoyerTout(evenement dossier: URL, progression: @escaping (Int, Int) -> Void) async -> Int {
        let liste = videosNonEnvoyees(dans: dossier)
        var faits = 0
        for v in liste {
            if (try? await Galerie.envoyer(v)) != nil { faits += 1 }
            progression(faits, liste.count)
        }
        await MainActor.run { self.majCompte() }
        return videosNonEnvoyees(dans: dossier).count
    }

    func majCompte() {
        enAttente = videosNonEnvoyees().count
    }
}

actor VerrouEnvoi {
    private var occupe = false
    private var attente: [CheckedContinuation<Void, Never>] = []

    func prendre() async {
        if !occupe { occupe = true; return }
        await withCheckedContinuation { attente.append($0) }
    }

    func rendre() {
        if attente.isEmpty { occupe = false } else { attente.removeFirst().resume() }
    }
}
