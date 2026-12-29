import Foundation
import UIKit

/// Un événement rangé sur l'iPhone : Documents/evenements/<dossier>/
///   evenement.json, cadre.png, musique.*, prises/ (vidéos brutes), sorties/ (vidéos montées).
/// Le dossier Documents est visible dans l'app Fichiers (Sur mon iPhone › Booth360)
/// et depuis le PC (app Apple Devices › Fichiers), pour y déposer un événement préparé sur l'ordinateur.
struct EvenementLocal: Identifiable, Equatable {
    let dossier: URL
    var reglages: Evenement

    var id: String { dossier.path }
    var fichierJSON: URL { dossier.appendingPathComponent("evenement.json") }
    var dossierPrises: URL { dossier.appendingPathComponent("prises", isDirectory: true) }
    var dossierSorties: URL { dossier.appendingPathComponent("sorties", isDirectory: true) }

    var urlCadre: URL? {
        guard let c = reglages.cadre, !c.isEmpty else { return nil }
        return dossier.appendingPathComponent(c)
    }

    /// Cadre à poser pour ce type de séance (le sien, sinon le cadre principal).
    func urlCadre(pour t: TypeSeance) -> URL? {
        guard let c = reglages.cadre(pour: t), !c.isEmpty else { return nil }
        return dossier.appendingPathComponent(c)
    }

    var urlMusique: URL? {
        guard let m = reglages.musique?.fichier, !m.isEmpty else { return nil }
        return dossier.appendingPathComponent(m)
    }

    /// Prochain fichier de sortie : 001-20261213-153012-360.mp4 (…-photo.jpeg, …-boomerang.mp4, …-gif.gif).
    func prochaineSortie(type t: TypeSeance = .video360) -> URL {
        try? FileManager.default.createDirectory(at: dossierSorties, withIntermediateDirectories: true)
        let existantes = (try? FileManager.default.contentsOfDirectory(at: dossierSorties, includingPropertiesForKeys: nil)) ?? []
        let numero = existantes.filter { TypeSeance.estSortie($0) }.count + 1
        return dossierSorties.appendingPathComponent(String(format: "%03d-%@-%@", numero, Horodatage.maintenant(), t.finNom))
    }

    func nouvellePrise(extension ext: String) -> URL {
        try? FileManager.default.createDirectory(at: dossierPrises, withIntermediateDirectories: true)
        return dossierPrises.appendingPathComponent("prise-\(Horodatage.maintenant()).\(ext)")
    }
}

enum Horodatage {
    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    static func maintenant() -> String { format.string(from: Date()) }
}

final class Bibliotheque: ObservableObject {
    @Published private(set) var evenements: [EvenementLocal] = []
    /// Dossiers trouvés mais illisibles (evenement.json mal écrit, par exemple).
    @Published private(set) var problemes: [String] = []

    let documents: URL
    let racine: URL

    init() {
        documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        racine = documents.appendingPathComponent("evenements", isDirectory: true)
        try? FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
        recharger()
    }

    func recharger() {
        var liste: [EvenementLocal] = []
        var soucis: [String] = []
        // Les événements de l'app, plus ceux déposés directement dans Documents depuis le PC.
        for base in [racine, documents] {
            let contenus = (try? FileManager.default.contentsOfDirectory(
                at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for dossier in contenus where dossier.lastPathComponent != "evenements" || base != documents {
                let json = dossier.appendingPathComponent("evenement.json")
                guard FileManager.default.fileExists(atPath: json.path) else { continue }
                do {
                    let data = try Data(contentsOf: json)
                    let reglages = try JSONDecoder().decode(Evenement.self, from: data)
                    liste.append(EvenementLocal(dossier: dossier, reglages: reglages))
                } catch {
                    soucis.append("\(dossier.lastPathComponent) : evenement.json illisible (\(error.localizedDescription))")
                }
            }
        }
        assurerReferences(&liste)
        // Dernier événement créé en haut, comme sur le PC (demande de NicosS, 28/12/2026).
        liste.sort { ($0.reglages.creeLe ?? "", $0.reglages.date ?? "") > ($1.reglages.creeLe ?? "", $1.reglages.date ?? "") }
        evenements = liste
        problemes = soucis
    }

    func evenement(id: String) -> EvenementLocal? {
        evenements.first { $0.id == id }
    }

    /// Crée un événement depuis l'iPhone.
    /// `copieDe` : événement dont on reprend tous les réglages (montage, cadrage, fondus…).
    func creer(nom: String, date: Date, cadre: Data?, extensionCadre: String, musique: URL?, debutMusique: Double = 0,
               dureeCapture: Double, types: [TypeSeance] = [.video360], cadresTypes: [TypeSeance: Data] = [:],
               photo: ReglagesPhoto = ReglagesPhoto(), decompte: Double? = nil, annonce: Bool? = nil,
               copieDe: EvenementLocal? = nil) throws -> EvenementLocal {
        var r = copieDe?.reglages ?? Evenement()
        r.cadre = nil
        r.cadres = nil
        r.types = (types.isEmpty ? [.video360] : types).map(\.rawValue)
        r.nom = nom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Événement" : nom
        r.date = Evenement.formatDate.string(from: date)
        r.capture.dureeS = dureeCapture
        if let decompte { r.capture.compteAReboursS = decompte }
        if let annonce { r.capture.annonce = annonce }
        r.reference = Self.nouvelleReference(date: r.date, existantes: referencesConnues())
        r.galerieId = r.reference
        r.creeLe = ISO8601DateFormatter().string(from: Date())
        let musiqueAvant = r.musique
        r.musique = nil
        let dossier = dossierLibre(pour: "\(r.date ?? "")-\(r.nom)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        if let cadre {
            let nomCadre = "cadre.\(extensionCadre.isEmpty ? "png" : extensionCadre.lowercased())"
            try cadre.write(to: dossier.appendingPathComponent(nomCadre))
            r.cadre = nomCadre
        }
        try Self.ecrireCadresTypes(cadresTypes, types: types, reglages: &r, dossier: dossier)
        try photo.ecrire(dans: &r, dossier: dossier)
        if let musique {
            let ext = musique.pathExtension.isEmpty ? "m4a" : musique.pathExtension.lowercased()
            let nomMusique = "musique.\(ext)"
            try FileManager.default.copyItem(at: musique, to: dossier.appendingPathComponent(nomMusique))
            var m = musiqueAvant ?? ReglagesMusique()
            m.fichier = nomMusique
            m.debutS = max(0, debutMusique)
            r.musique = m
        }
        let e = EvenementLocal(dossier: dossier, reglages: r)
        try enregistrer(e)
        Self.ecrireGalerieId(e)
        if let source = copieDe {
            Journal.ajouter(dossier, "Créé par copie de \(source.reglages.reference ?? "?") « \(source.reglages.nom) » · réf. \(r.reference ?? "?")")
            Journal.ajouter(source.dossier, "Copié vers \(r.reference ?? "?") « \(r.nom) »")
        } else {
            Journal.ajouter(dossier, "Créé sur l'iPhone · réf. \(r.reference ?? "?")")
        }
        Journal.ajouter(dossier, Self.resume(r))
        recharger()
        EvenementsEnLigne.partage.aSauvegarder(e)
        return e
    }

    /// Modifie un événement existant (nom, date, cadre, musique, durée de prise). La référence et la galerie ne changent pas.
    func mettreAJour(_ e: EvenementLocal, nom: String, date: Date, cadre: Data?, extensionCadre: String,
                     musique: URL?, debutMusique: Double, dureeCapture: Double,
                     types: [TypeSeance]? = nil, cadresTypes: [TypeSeance: Data]? = nil,
                     photo: ReglagesPhoto? = nil, decompte: Double? = nil, annonce: Bool? = nil) throws -> EvenementLocal {
        var r = e.reglages
        let avant = r
        if let types { r.types = (types.isEmpty ? [.video360] : types).map(\.rawValue) }
        if let photo { try photo.ecrire(dans: &r, dossier: e.dossier) }
        if let cadresTypes {
            try Self.ecrireCadresTypes(cadresTypes, types: r.typesSeance, reglages: &r, dossier: e.dossier)
        }
        r.nom = nom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? r.nom : nom
        r.date = Evenement.formatDate.string(from: date)
        r.capture.dureeS = dureeCapture
        if let decompte { r.capture.compteAReboursS = decompte }
        if let annonce { r.capture.annonce = annonce }
        let fm = FileManager.default
        let ancienCadre = e.urlCadre.flatMap { try? Data(contentsOf: $0) }
        // Cadre
        if let cadre {
            let nomCadre = "cadre.\(extensionCadre.isEmpty ? "png" : extensionCadre.lowercased())"
            if let ancien = e.urlCadre, ancien.lastPathComponent != nomCadre { try? fm.removeItem(at: ancien) }
            try cadre.write(to: e.dossier.appendingPathComponent(nomCadre), options: .atomic)
            r.cadre = nomCadre
        } else {
            if let ancien = e.urlCadre { try? fm.removeItem(at: ancien) }
            r.cadre = nil
        }
        // Musique
        if let musique {
            if musique.standardizedFileURL != e.urlMusique?.standardizedFileURL {
                let ext = musique.pathExtension.isEmpty ? "m4a" : musique.pathExtension.lowercased()
                let nomMusique = "musique.\(ext)"
                let dest = e.dossier.appendingPathComponent(nomMusique)
                let temp = e.dossier.appendingPathComponent("musique-nouvelle.\(ext)")
                try? fm.removeItem(at: temp)
                try fm.copyItem(at: musique, to: temp)
                if let ancien = e.urlMusique { try? fm.removeItem(at: ancien) }
                try? fm.removeItem(at: dest)
                try fm.moveItem(at: temp, to: dest)
                var m = r.musique ?? ReglagesMusique()
                m.fichier = nomMusique
                r.musique = m
            }
            r.musique?.debutS = max(0, debutMusique)
        } else {
            if let ancien = e.urlMusique { try? fm.removeItem(at: ancien) }
            r.musique = nil
        }
        let n = EvenementLocal(dossier: e.dossier, reglages: r)
        try enregistrer(n)
        Journal.ajouter(e.dossier, "Modifié sur l'iPhone : " + Self.changements(avant, r, cadreRemplace: cadre != nil && ancienCadre != nil && cadre != ancienCadre,
                                                                                musiqueRemplacee: musique != nil && musique?.standardizedFileURL != e.urlMusique?.standardizedFileURL))
        recharger()
        EvenementsEnLigne.partage.aSauvegarder(n)
        return n
    }

    /// Écrit un cadre PNG par type coché (cadre-photo.png…) et efface ceux qui ne servent plus.
    static func ecrireCadresTypes(_ cadres: [TypeSeance: Data], types: [TypeSeance], reglages r: inout Evenement, dossier: URL) throws {
        var noms: [String: String] = [:]
        for t in TypeSeance.allCases where t != .video360 {
            let url = dossier.appendingPathComponent(t.nomCadre)
            if let d = cadres[t], types.contains(t) {
                try d.write(to: url, options: .atomic)
                noms[t.rawValue] = t.nomCadre
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        r.cadres = noms.isEmpty ? nil : noms
    }

    // MARK: - Références et galerie

    /// Références déjà prises : celles de cet iPhone et celles des événements en ligne (autres iPhones, PC).
    func referencesConnues() -> Set<String> {
        Set(evenements.compactMap { $0.reglages.reference }).union(EvenementsEnLigne.partage.liste.map(\.reference))
    }

    /// Événement lu dans un fichier .booth360.json et rangé à part (dossier temporaire) :
    /// sert de modèle pour « Dupliquer » un événement fait sur un autre iPhone ou sur le PC.
    func modeleDepuisFichier(_ url: URL) throws -> EvenementLocal {
        let data = try Data(contentsOf: url)
        guard let brut = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ErreurMontage.message("Ce fichier n'est pas un événement Booth 360.")
        }
        var reglages = try JSONDecoder().decode(Evenement.self, from: data)
        let dossier = FileManager.default.temporaryDirectory
            .appendingPathComponent("modeles", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        try ecrireFichiersIntegres(brut, reglages: &reglages, dossier: dossier)
        return EvenementLocal(dossier: dossier, reglages: reglages)
    }

    /// 360FWI-AAMMJJ-HHMM : date de l'événement + heure de création. Déjà prise : minute suivante.
    static func nouvelleReference(date: String?, existantes: Set<String>, maintenant: Date = Date()) -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        let fj = DateFormatter(); fj.locale = posix; fj.dateFormat = "yyMMdd"
        let fh = DateFormatter(); fh.locale = posix; fh.dateFormat = "HHmm"
        let jour = fj.string(from: date.flatMap { Evenement.formatDate.date(from: $0) } ?? maintenant)
        for i in 0..<1440 {
            let ref = "\(Marque.prefixe)\(jour)-\(fh.string(from: maintenant.addingTimeInterval(Double(i) * 60)))"
            if !existantes.contains(ref) { return ref }
        }
        return "\(Marque.prefixe)\(jour)-\(Int.random(in: 1000...9999))"
    }

    /// galerie-id.txt (lu par Galerie) toujours en accord avec la fiche de l'événement.
    static func ecrireGalerieId(_ e: EvenementLocal) {
        guard let g = e.reglages.galerieId, !g.isEmpty else { return }
        let f = e.dossier.appendingPathComponent("galerie-id.txt")
        let actuel = (try? String(contentsOf: f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if actuel != g { try? g.write(to: f, atomically: true, encoding: .utf8) }
    }

    /// Événements d'avant les références : on leur en donne une. Ceux qui ont déjà une galerie la gardent
    /// (les QR codes déjà donnés restent bons).
    private func assurerReferences(_ liste: inout [EvenementLocal]) {
        var refs = Set(liste.compactMap { $0.reglages.reference })
        for i in liste.indices {
            var e = liste[i]
            var change = false
            if e.reglages.reference == nil {
                let ref = Self.nouvelleReference(date: e.reglages.date, existantes: refs)
                refs.insert(ref)
                e.reglages.reference = ref
                change = true
                Journal.ajouter(e.dossier, "Référence attribuée : \(ref)")
            }
            if e.reglages.galerieId == nil {
                let f = e.dossier.appendingPathComponent("galerie-id.txt")
                let ancien = (try? String(contentsOf: f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
                e.reglages.galerieId = (ancien?.isEmpty == false) ? ancien : e.reglages.reference
                change = true
            }
            if e.reglages.creeLe == nil {
                let date = (try? e.dossier.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                e.reglages.creeLe = ISO8601DateFormatter().string(from: date)
                change = true
            }
            if change { try? enregistrer(e) }
            Self.ecrireGalerieId(e)
            liste[i] = e
        }
    }

    // MARK: - Résumés pour le journal

    static func resume(_ r: Evenement) -> String {
        var t = "Réglages : prise \(String(format: "%g", r.capture.dureeS)) s · cadre \(r.cadre ?? "aucun")"
        if let m = r.musique, let f = m.fichier { t += " · musique \(f) (départ \(String(format: "%.1f", m.debutS)) s)" } else { t += " · sans musique" }
        return t
    }

    static func changements(_ a: Evenement, _ b: Evenement, cadreRemplace: Bool, musiqueRemplacee: Bool) -> String {
        var c: [String] = []
        if a.nom != b.nom { c.append("nom « \(a.nom) » → « \(b.nom) »") }
        if a.date != b.date { c.append("date \(a.date ?? "-") → \(b.date ?? "-")") }
        if a.capture.dureeS != b.capture.dureeS { c.append("prise \(String(format: "%g", a.capture.dureeS)) s → \(String(format: "%g", b.capture.dureeS)) s") }
        if cadreRemplace { c.append("nouveau cadre") } else if a.cadre != b.cadre { c.append(b.cadre == nil ? "cadre retiré" : "cadre ajouté") }
        if a.typesSeance != b.typesSeance { c.append("types : " + b.typesSeance.map(\.titre).joined(separator: ", ")) }
        if (a.cadres ?? [:]) != (b.cadres ?? [:]) { c.append("cadres par type modifiés") }
        if a.formatDesPhotos != b.formatDesPhotos { c.append("format photo : " + b.formatDesPhotos.titre) }
        if a.decorPhoto != b.decorPhoto || a.fondPhoto != b.fondPhoto { c.append("décor des photos modifié") }
        if a.fondDerriere != b.fondDerriere || a.fondDerriereCouleur != b.fondDerriereCouleur { c.append("fond derrière les invités : \(b.fondDerriere ?? "vrai décor")") }
        if a.beaute != b.beaute { c.append("filtre beauté : \(RetouchePhoto.niveaux[min(3, max(0, b.beaute ?? 0))])") }
        if a.questions != b.questions { c.append("questionnaire : \(b.questions?.count ?? 0) question(s)") }
        if a.forfaitPhotos != b.forfaitPhotos { c.append("photos vendues : \(a.forfaitPhotos ?? 0) → \(b.forfaitPhotos ?? 0)") }
        if a.choixDesInvites != b.choixDesInvites { c.append("choix des invités : " + (b.choixInvites?.joined(separator: ", ") ?? "aucun")) }
        if musiqueRemplacee { c.append("nouvelle musique") } else if (a.musique?.fichier) != (b.musique?.fichier) { c.append(b.musique == nil ? "musique retirée" : "musique ajoutée") }
        if let x = a.musique?.debutS, let y = b.musique?.debutS, abs(x - y) > 0.01, !musiqueRemplacee { c.append(String(format: "départ musique %.1f s → %.1f s", x, y)) }
        return c.isEmpty ? "aucun changement" : c.joined(separator: " · ")
    }

    /// Copie dans l'app un dossier d'événement préparé sur le PC (choisi dans l'app Fichiers).
    func importerDossier(_ source: URL) throws -> EvenementLocal {
        let acces = source.startAccessingSecurityScopedResource()
        defer { if acces { source.stopAccessingSecurityScopedResource() } }

        let dest = dossierLibre(pour: source.lastPathComponent)
        var erreurCoordination: NSError?
        var erreurCopie: Error?
        // Le coordinateur télécharge d'abord les fichiers restés dans iCloud Drive ou OneDrive.
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &erreurCoordination) { url in
            do {
                try FileManager.default.copyItem(at: url, to: dest)
            } catch {
                erreurCopie = error
            }
        }
        if let e = erreurCoordination { throw e }
        if let e = erreurCopie { throw e }

        let json = dest.appendingPathComponent("evenement.json")
        guard let data = try? Data(contentsOf: json) else {
            try? FileManager.default.removeItem(at: dest)
            throw ErreurMontage.message("Ce dossier ne contient pas de fichier evenement.json.")
        }
        let reglages: Evenement
        do {
            reglages = try JSONDecoder().decode(Evenement.self, from: data)
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw ErreurMontage.message("evenement.json illisible : \(error.localizedDescription)")
        }
        recharger()
        return EvenementLocal(dossier: dest, reglages: reglages)
    }

    /// Importe ce que l'utilisateur a choisi : un dossier d'événement, ou un fichier unique
    /// Nom.booth360.json préparé avec l'éditeur du PC.
    func importer(_ url: URL) throws -> EvenementLocal {
        let estDossier = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? url.hasDirectoryPath
        return estDossier ? try importerDossier(url) : try importerFichierUnique(url)
    }

    /// Fichier unique de l'éditeur PC : evenement.json + cadre_base64 / musique_base64 (et leurs noms).
    /// On recrée le dossier habituel : evenement.json, cadre.*, musique.*
    func importerFichierUnique(_ source: URL) throws -> EvenementLocal {
        let acces = source.startAccessingSecurityScopedResource()
        defer { if acces { source.stopAccessingSecurityScopedResource() } }

        var erreurCoordination: NSError?
        var lu: Result<Data, Error> = .failure(ErreurMontage.message("Fichier illisible."))
        // Le coordinateur télécharge d'abord le fichier s'il est resté dans le nuage (iCloud, Drive…).
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &erreurCoordination) { url in
            lu = Result { try Data(contentsOf: url) }
        }
        if let e = erreurCoordination { throw e }
        let data = try lu.get()

        guard let brut = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ErreurMontage.message("Ce fichier n'est pas un événement Booth 360 (fichier .booth360.json attendu).")
        }
        var reglages: Evenement
        do {
            reglages = try JSONDecoder().decode(Evenement.self, from: data)
        } catch {
            throw ErreurMontage.message("Événement illisible : \(error.localizedDescription)")
        }

        // Même référence qu'un événement déjà sur l'iPhone : on met à jour celui-là (même galerie, vidéos gardées).
        if let ref = reglages.reference, let existant = evenements.first(where: { $0.reglages.reference == ref }) {
            return try mettreAJourDepuisPC(existant, reglages: reglages, brut: brut)
        }
        dernierImportMiseAJour = false
        if reglages.reference == nil {   // fichier fait avant les références
            reglages.reference = Self.nouvelleReference(date: reglages.date, existantes: referencesConnues())
        }
        if reglages.galerieId == nil { reglages.galerieId = reglages.reference }
        if reglages.creeLe == nil { reglages.creeLe = ISO8601DateFormatter().string(from: Date()) }

        let dossier = dossierLibre(pour: "\(reglages.date ?? "")-\(reglages.nom)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        do {
            try ecrireFichiersIntegres(brut, reglages: &reglages, dossier: dossier)
            let e = EvenementLocal(dossier: dossier, reglages: reglages)
            try enregistrer(e)
            Self.ecrireGalerieId(e)
            if let ancien = brut["journal"] as? String, !ancien.isEmpty {
                // Événement repris depuis la liste en ligne : on garde son journal pour le dépannage.
                try? ancien.write(to: Journal.fichier(dossier), atomically: true, encoding: .utf8)
                Journal.ajouter(dossier, "Repris sur cet iPhone · réf. \(reglages.reference ?? "?")")
            } else {
                Journal.ajouter(dossier, "Importé depuis le PC · réf. \(reglages.reference ?? "?")")
            }
            Journal.ajouter(dossier, Self.resume(reglages))
            if let quand = brut["cloture_le"] as? String { Cloture.marquer(dossier, dateEnLigne: quand, par: brut["cloture_par"] as? String) }
            recharger()
            EvenementsEnLigne.partage.aSauvegarder(e)
            return e
        } catch {
            try? FileManager.default.removeItem(at: dossier)
            throw error
        }
    }

    /// Vrai si le dernier import a mis à jour un événement existant (au lieu d'en créer un).
    private(set) var dernierImportMiseAJour = false

    private func mettreAJourDepuisPC(_ existant: EvenementLocal, reglages recu: Evenement, brut: [String: Any]) throws -> EvenementLocal {
        var r = recu
        let avant = existant.reglages
        r.galerieId = avant.galerieId ?? recu.galerieId ?? recu.reference   // la galerie déjà utilisée ne change pas
        r.creeLe = avant.creeLe ?? recu.creeLe
        let fm = FileManager.default
        let ancienCadre = existant.urlCadre.flatMap { try? Data(contentsOf: $0) }
        let ancienneMusique = existant.urlMusique.flatMap { try? Data(contentsOf: $0) }
        // Fichiers neufs dans un dossier à part, puis on remplace : rien n'est perdu si le fichier est abîmé.
        let temp = existant.dossier.appendingPathComponent("import-en-cours", isDirectory: true)
        try? fm.removeItem(at: temp)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        try ecrireFichiersIntegres(brut, reglages: &r, dossier: temp)
        if let c = existant.urlCadre { try? fm.removeItem(at: c) }
        if let m = existant.urlMusique { try? fm.removeItem(at: m) }
        for t in TypeSeance.allCases where t != .video360 {
            try? fm.removeItem(at: existant.dossier.appendingPathComponent(t.nomCadre))
        }
        if let f = existant.urlFondPhoto { try? fm.removeItem(at: f) }
        try? fm.removeItem(at: existant.dossier.appendingPathComponent(RetouchePhoto.nomImage))
        for nom in [r.cadre, r.musique?.fichier, r.fondPhoto, r.fondDerriereImage].compactMap({ $0 }) + Array((r.cadres ?? [:]).values) {
            let dest = existant.dossier.appendingPathComponent(nom)
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: temp.appendingPathComponent(nom), to: dest)
        }
        let e = EvenementLocal(dossier: existant.dossier, reglages: r)
        try enregistrer(e)
        Self.ecrireGalerieId(e)
        let nouveauCadre = e.urlCadre.flatMap { try? Data(contentsOf: $0) }
        let nouvelleMusique = e.urlMusique.flatMap { try? Data(contentsOf: $0) }
        Journal.ajouter(existant.dossier, "Mis à jour depuis le PC : " + Self.changements(avant, r,
            cadreRemplace: ancienCadre != nil && nouveauCadre != nil && ancienCadre != nouveauCadre,
            musiqueRemplacee: ancienneMusique != nil && nouvelleMusique != nil && ancienneMusique != nouvelleMusique))
        if let quand = brut["cloture_le"] as? String, Cloture.info(existant.dossier) == nil {
            Cloture.marquer(existant.dossier, dateEnLigne: quand, par: brut["cloture_par"] as? String)
        }
        dernierImportMiseAJour = true
        recharger()
        EvenementsEnLigne.partage.aSauvegarder(e)
        return e
    }

    /// Écrit le cadre et la musique intégrés au fichier du PC (base64) dans `dossier`.
    private func ecrireFichiersIntegres(_ brut: [String: Any], reglages: inout Evenement, dossier: URL) throws {
        if let b64 = brut["cadre_base64"] as? String, !b64.isEmpty {
            guard let octets = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                throw ErreurMontage.message("Le cadre intégré au fichier est abîmé.")
            }
            let nom = Self.nomSimple(reglages.cadre ?? (brut["cadre_nom"] as? String), defaut: "cadre", extensionParDefaut: "png")
            try octets.write(to: dossier.appendingPathComponent(nom))
            reglages.cadre = nom
        } else {
            reglages.cadre = nil   // le fichier ne contient pas de cadre : pas de cadre plutôt qu'une erreur au montage
        }
        // Cadres par type (photo, boomerang, GIF) : { "photo": "<base64>", … }
        var noms: [String: String] = [:]
        if let parType = brut["cadres_base64"] as? [String: Any] {
            for t in TypeSeance.allCases where t != .video360 {
                guard let b64 = parType[t.rawValue] as? String, !b64.isEmpty else { continue }
                guard let octets = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                    throw ErreurMontage.message("Le cadre « \(t.titre) » intégré au fichier est abîmé.")
                }
                try octets.write(to: dossier.appendingPathComponent(t.nomCadre))
                noms[t.rawValue] = t.nomCadre
            }
        }
        reglages.cadres = noms.isEmpty ? nil : noms
        // Grande photo du décor « Ma photo ».
        if let b64 = brut["fond_photo_base64"] as? String, let octets = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !octets.isEmpty {
            try octets.write(to: dossier.appendingPathComponent(ReglagesPhoto.nomFond))
            reglages.fondPhoto = ReglagesPhoto.nomFond
        } else {
            reglages.fondPhoto = nil
        }
        // Image à mettre derrière les invités.
        if let b64 = brut["fond_derriere_base64"] as? String, let octets = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !octets.isEmpty {
            try octets.write(to: dossier.appendingPathComponent(RetouchePhoto.nomImage))
            reglages.fondDerriereImage = RetouchePhoto.nomImage
        } else {
            reglages.fondDerriereImage = nil
        }
        if let b64 = brut["musique_base64"] as? String, !b64.isEmpty {
            guard let octets = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                throw ErreurMontage.message("La musique intégrée au fichier est abîmée.")
            }
            var m = reglages.musique ?? ReglagesMusique()
            let nom = Self.nomSimple(m.fichier ?? (brut["musique_nom"] as? String), defaut: "musique", extensionParDefaut: "mp3")
            try octets.write(to: dossier.appendingPathComponent(nom))
            m.fichier = nom
            reglages.musique = m
        } else {
            reglages.musique = nil  // pas de musique dans le fichier : vidéo muette
        }
    }

    /// Garde seulement un nom de fichier simple (pas de dossier), ex. « musique.mp3 ».
    private static func nomSimple(_ nom: String?, defaut: String, extensionParDefaut: String) -> String {
        let dernier = (nom ?? "").components(separatedBy: CharacterSet(charactersIn: "/\\")).last ?? ""
        let ext = (dernier as NSString).pathExtension.lowercased()
        return "\(defaut).\(ext.isEmpty ? extensionParDefaut : ext)"
    }

    func enregistrer(_ e: EvenementLocal) throws {
        let encodeur = JSONEncoder()
        encodeur.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encodeur.encode(e.reglages).write(to: e.fichierJSON, options: .atomic)
    }

    func supprimer(_ e: EvenementLocal) {
        try? FileManager.default.removeItem(at: e.dossier)
        recharger()
    }

    /// Photos et vidéos finies de l'événement, la plus récente en premier.
    func sorties(de e: EvenementLocal) -> [URL] {
        let contenus = (try? FileManager.default.contentsOfDirectory(
            at: e.dossierSorties, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return contenus
            .filter { TypeSeance.estSortie($0) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func dossierLibre(pour nom: String) -> URL {
        let base = Self.slug(nom)
        var candidat = racine.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidat.path) {
            candidat = racine.appendingPathComponent("\(base)-\(n)", isDirectory: true)
            n += 1
        }
        return candidat
    }

    static func slug(_ texte: String) -> String {
        let plie = texte.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")).lowercased()
        var res = ""
        var tiret = false
        for c in plie.unicodeScalars {
            if c.isASCII && CharacterSet.alphanumerics.contains(c) {
                res.unicodeScalars.append(c)
                tiret = false
            } else if !tiret && !res.isEmpty {
                res += "-"
                tiret = true
            }
        }
        while res.hasSuffix("-") { res.removeLast() }
        return res.isEmpty ? "evenement" : String(res.prefix(60))
    }
}
