import Foundation

/// Journal de l'événement pour le dépannage : <événement>/journal.txt, une ligne datée par action
/// (création, import, changement de cadre ou de musique, vidéos, envois, clôture).
/// Jamais de numéro ni d'adresse de client dedans.
enum Journal {
    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func fichier(_ dossier: URL) -> URL { dossier.appendingPathComponent("journal.txt") }

    static func ajouter(_ dossier: URL, _ texte: String) {
        let ligne = "\(format.string(from: Date()))  \(texte)\n"
        let f = fichier(dossier)
        guard let d = ligne.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: f) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: d)
        } else {
            try? d.write(to: f, options: .atomic)
        }
    }

    /// Copie à partager : en-tête (référence, nom, version de l'app) + journal.
    static func copiePourEnvoi(_ e: EvenementLocal) -> URL {
        let r = e.reglages
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let nbVideos = ((try? FileManager.default.contentsOfDirectory(at: e.dossierSorties, includingPropertiesForKeys: nil)) ?? [])
            .filter { TypeSeance.estSortie($0) }.count
        var texte = """
        360 FWI App – journal de l'événement
        Référence : \(r.reference ?? "?")
        Événement : \(r.nom) (\(r.date ?? "sans date"))
        Galerie : \(r.galerieId ?? "?")
        Photos et vidéos sur l'iPhone : \(nbVideos)
        Types : \(r.typesSeance.map(\.titre).joined(separator: ", "))\(r.typesSeance.contains(.photo) ? " · format photo : " + r.formatDesPhotos.titre : "")
        App : version \(version)

        """
        texte += (try? String(contentsOf: fichier(e.dossier), encoding: .utf8)) ?? "(journal vide)\n"
        let nom = "Journal \(r.reference ?? "evenement").txt"
        let sortie = FileManager.default.temporaryDirectory.appendingPathComponent(nom)
        try? texte.write(to: sortie, atomically: true, encoding: .utf8)
        return sortie
    }
}
