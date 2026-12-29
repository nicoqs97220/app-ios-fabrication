#if DEBUG
import SwiftUI
import AVFoundation
import CoreImage

/// Essai complet avec de faux événements, dans le simulateur (ECRAN=essai) : création, séance, montage avec cadre,
/// QR code, envoi dans une galerie d'essai, compteur, impression. Rapport et fichiers dans Documents/essai.
/// Absent de la version installée sur les téléphones.
struct EssaiView: View {
    @State var lignes: [String] = []

    var body: some View {
        ScrollView { VStack(alignment: .leading) { ForEach(lignes, id: \.self) { Text($0).font(.caption2.monospaced()) } }.padding() }
            .task { await Essai { lignes.append($0) }.tout() }
    }
}

@MainActor
final class Essai {
    let dire: (String) -> Void
    let sortie: URL
    let biblio = Bibliotheque()
    private var rapport = ""

    init(_ dire: @escaping (String) -> Void) {
        self.dire = dire
        sortie = biblio.documents.appendingPathComponent("essai", isDirectory: true)
        try? FileManager.default.removeItem(at: sortie)
        try? FileManager.default.createDirectory(at: sortie, withIntermediateDirectories: true)
    }

    private let debut = Date()
    private func note(_ ok: Bool, _ t: String) {
        let l = (ok ? "OK    " : "ECHEC ") + t
        rapport += l + String(format: " [%.0f s]", Date().timeIntervalSince(debut)) + "\n"
        dire(l)
        try? rapport.write(to: sortie.appendingPathComponent("rapport.txt"), atomically: true, encoding: .utf8)
    }

    private func copier(_ u: URL, _ nom: String) {
        try? FileManager.default.copyItem(at: u, to: sortie.appendingPathComponent(nom + "." + u.pathExtension))
    }

    private func lireQR(_ i: UIImage?) -> String? {
        guard let c = i?.cgImage else { return nil }
        let blanc = CIImage(cgImage: c).composited(over: CIImage(color: .white).cropped(to: CGRect(x: -60, y: -60, width: c.width + 120, height: c.height + 120)))
        let d = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
        return (d?.features(in: blanc).first as? CIQRCodeFeature)?.messageString
    }

    private func seance(_ e: EvenementLocal, _ type: TypeSeance, _ source: URL, demo: Bool = false) async -> URL? {
        let s = Seance()
        await s.executer(evenement: e, type: type, source: .photo, ble: GoProBLE(), wifi: GoProWiFi(), camera: CameraIPhone(),
                         cameraPhoto: CameraPhoto(), videoImportee: source, demo: demo)
        if case .erreur(let m) = s.etape { note(false, "\(type.titre) : \(m)") }
        for a in s.resultat?.avertissements ?? [] { note(true, "\(type.titre), remarque : \(a)") }
        return s.resultat?.video
    }

    func tout() async {
        do {
            contacts()
            questionnaire()
            // -essai.partie photos, videos (360), boomerang ou gif : quatre essais côte à côte, sans rien retirer.
            let partie = UserDefaults.standard.string(forKey: "essai.partie") ?? "tout"
            if partie == "tout" || partie == "photos" {
                try await retouches()
                try await photos()
                await diaporama()
            }
            if partie == "tout" || partie == "photographe" { try await photographe() }
            if partie != "photos" && partie != "photographe" { try await videos(partie) }
        } catch { note(false, "arrêt : \(error.localizedDescription)") }
        rapport += "FIN\n"
        try? rapport.write(to: sortie.appendingPathComponent("rapport.txt"), atomically: true, encoding: .utf8)
        dire("FIN")
    }

    /// Faux appareil photo (outils/faux-appareil.py) : chaque marque annonce ses photos à sa façon. Pas la preuve d'un vrai appareil.
    private func photographe() async throws {
        let base = URL(string: "http://localhost:8790")!
        struct Etat: Decodable { let vendeur: Int; let nom: String; let prises: Int; let lues: Int; let refus: [String] }
        func demander(_ p: String) async throws -> Etat {
            try JSONDecoder().decode(Etat.self, from: try await URLSession.shared.data(from: base.appendingPathComponent(p)).0)
        }
        for marque in ["canon", "nikon", "nikonz", "sony", "fuji", "autre"] {
            let a = try await demander("marque/\(marque)")
            var p = ReglagesPhoto(); p.format = .ecran
            let e = try biblio.creer(nom: "Photographe \(marque)", date: Date(), cadre: nil, extensionCadre: "png", musique: nil, dureeCapture: 9, types: [.photo], photo: p)
            let reception = Reception(), avecCadre = marque == "nikon"
            await AppareilPhotoUSB.partage.brancherFaux(base.appendingPathComponent("ptp"), marque: a.vendeur, nom: a.nom)
            let tache = Task { @MainActor in await AppareilPhotoUSB.partage.recevoir { await reception.traiter($0, e, avecCadre: avecCadre) } }
            for _ in 0..<3 { _ = try await demander("photo"); try await Task.sleep(nanoseconds: 300_000_000) }
            for _ in 0..<120 where await reception.recues < 3 { try await Task.sleep(nanoseconds: 500_000_000) }
            try await Task.sleep(nanoseconds: 3_000_000_000)   // une photo reçue deux fois se verrait ici
            for _ in 0..<2 { _ = try await demander("brute") }
            for _ in 0..<40 where await AppareilPhotoUSB.partage.brutesDeSuite < 2 { try await Task.sleep(nanoseconds: 500_000_000) }
            let alerte = await AppareilPhotoUSB.partage.brutesDeSuite >= 2
            tache.cancel(); await tache.value
            let l = biblio.sorties(de: e), fin = try await demander("etat"), n = await reception.recues
            note(n == 3 && l.count == 3 && fin.lues == 3 && fin.refus.isEmpty, "\(marque) : \(n) photos reçues sur 3, \(l.count) dans l'événement, refus : \(fin.refus)")
            note(alerte, "\(marque) : RAW seul signalé")
            if let u = l.first, let i = UIImage(contentsOfFile: u.path) {
                let large = i.size.width * i.scale, haut = i.size.height * i.scale
                note(avecCadre ? (large == 1080 && haut == 1920) : (max(large, haut) <= 3000 && large != 1080), "\(marque) : photo \(Int(large))×\(Int(haut)) \(avecCadre ? "avec le cadre" : "entière")")
                copier(u, "photographe-\(marque)")
                await verifierEnvoi(u, "photographe \(marque)")
            } else { note(false, "\(marque) : photo illisible") }
            if n != 3 { note(true, "message affiché : " + (await reception.message ?? "aucun")) }
            if marque == "canon" {
                let brut = try await URLSession.shared.data(from: base.appendingPathComponent("jpeg")).0, net = Reception.sansRemplissage(brut)
                note(true, "photo complétée de zéros : \(brut.count) octets, ouverte \(MontagePhoto.reduire(brut, cote: 3000) != nil) ; sans les zéros : \(net.count) octets, ouverte \(MontagePhoto.reduire(net, cote: 3000) != nil)")
            }
            if n != 3 { for x in await AppareilPhotoUSB.partage.lignes { note(true, "journal : " + x) } }
        }
    }

    private func photos() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("essai-photo.jpg")
        guard let c = MontagePhoto.exemple(0, CGSize(width: 1600, height: 2000)) else { return note(false, "photo d'essai") }
        try UIImage(cgImage: c).jpegData(compressionQuality: 0.95)?.write(to: tmp)
        for (n, f) in FormatPhoto.allCases.enumerated() {
            var p = ReglagesPhoto()
            p.format = f
            p.decor = DecorPhoto.modeles[n + 1].decor
            p.decor.texte = "Léa & Marc"
            p.decor.sousTexte = "28 décembre 2026"
            p.forfait = 3
            if f == .bandelette2 { p.decor.photoL = 0.8; p.decor.photoH = 0.6; p.decor.placer(.bas, f) }
            let e = try biblio.creer(nom: "Essai \(f.rawValue)", date: Date(), cadre: nil, extensionCadre: "png", musique: nil,
                                     dureeCapture: 9, types: [.photo], photo: p)
            let relu = biblio.evenement(id: e.id)
            note(relu?.reglages.decorPhoto == e.reglages.decorPhoto && relu?.reglages.forfaitPhotos == 3, "\(f.rawValue) : événement créé et relu")
            guard let u = await seance(e, .photo, tmp) else { note(false, "\(f.rawValue) : pas de photo finale"); continue }
            let i = UIImage(contentsOfFile: u.path)
            note(i.map { Int($0.size.width * $0.scale) == f.largeur && Int($0.size.height * $0.scale) == f.hauteur } ?? false,
                 "\(f.rawValue) : photo finale \(Int(i?.size.width ?? 0))×\(Int(i?.size.height ?? 0)), attendu \(f.largeur)×\(f.hauteur)")
            copier(u, "final-\(f.rawValue)")
            if f == .bandelette3 || f == .ecran {
                // Démo : petite, couverte de logos, rien dans l'événement.
                let avant = biblio.sorties(de: e).count
                if let v = await seance(e, .photo, tmp, demo: true) {
                    let j = UIImage(contentsOfFile: v.path)
                    note(j.map { max($0.size.width, $0.size.height) <= 480 } ?? false && biblio.sorties(de: e).count == avant && !v.path.hasPrefix(e.dossier.path), "\(f.rawValue) : démo petite et pas gardée")
                    copier(v, "demo-\(f.rawValue)")
                } else { note(false, "\(f.rawValue) : démo") }
            }
            await verifierEnvoi(u, f.rawValue)
            if let feuille = Impression.feuille(u) {
                note(feuille.size.height >= feuille.size.width, "\(f.rawValue) : feuille à imprimer \(Int(feuille.size.width))×\(Int(feuille.size.height))")
                try? feuille.jpegData(compressionQuality: 0.9)?.write(to: sortie.appendingPathComponent("feuille-\(f.rawValue).jpg"))
            } else { note(false, "\(f.rawValue) : feuille à imprimer") }
            dernierEvenement = e
            if f == .bandelette3 { await compteurEtImpression(e, tmp, u) }
        }
    }

    private func verifierEnvoi(_ u: URL, _ nom: String) async {
        guard let l = Galerie.liensPrevus(u) else { return note(false, "\(nom) : pas de lien") }
        note(lireQR(Galerie.qr(l.video)) == l.video, "\(nom) : QR de la photo relu, même adresse")
        note(lireQR(Galerie.qr(l.galerie)) == l.galerie, "\(nom) : QR de la galerie relu, même adresse")
        do {
            let r = try await Galerie.envoyer(u)
            note(r == l, "\(nom) : envoyé, adresse identique à celle du QR")
            let (d, _) = try await URLSession.shared.data(from: URL(string: l.video)!)
            note(d == (try? Data(contentsOf: u)), "\(nom) : le lien rend exactement le fichier (\(d.count / 1024) Ko)")
        } catch { note(false, "\(nom) : envoi : \(error.localizedDescription)") }
    }

    private func compteurEtImpression(_ e: EvenementLocal, _ photo: URL, _ premiere: URL) async {
        func verifie(_ n: Int, _ quoi: String) { let u = CompteurPhotos.utilisees(e.dossier); note(u == n, "compteur : \(quoi) → \(u) utilisée(s), attendu \(n)") }
        verifie(1, "une photo faite")
        let p = Impression.partage
        if p.imprimante != nil {
            for k in 1...2 {
                p.imprimer(premiere)
                for _ in 0..<120 where p.enCours { try? await Task.sleep(nanoseconds: 500_000_000) }
                note(p.file.isEmpty && !p.enCours, "impression \(k) : \(p.message ?? "sans réponse")")
            }
            verifie(p.file.isEmpty ? 2 : 1, "un tirage en plus")
        } else { note(false, "impression : pas d'imprimante d'essai") }
        let avant = CompteurPhotos.utilisees(e.dossier)
        guard let deux = await seance(e, .photo, photo) else { return note(false, "deuxième photo") }
        verifie(avant + 1, "deuxième photo")
        do {
            try await Galerie.retirer(deux)
            verifie(avant, "deuxième photo supprimée")
        } catch { note(false, "suppression : \(error.localizedDescription)") }
        // Photo faite par un autre téléphone du même événement.
        if let a = Galerie.adresse, let j = Galerie.jeton, let url = URL(string: "\(a)/envoi/\(j)/\(Galerie.identifiant(evenement: e.dossier))/001-20260101-000000-photo.jpg") {
            var r = URLRequest(url: url); r.httpMethod = "PUT"
            _ = try? await URLSession.shared.upload(for: r, from: Data([1, 2, 3]))
            await CompteurPhotos.partage.actualiser(e.dossier)
            verifie(avant + 1, "photo d'un autre téléphone")
        }
    }

    private func videos(_ partie: String) async throws {
        let cadre = UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 1920), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false; return f }()).image { c in
            UIColor.systemPink.setStroke()
            c.cgContext.stroke(CGRect(x: 30, y: 30, width: 1020, height: 1860), width: 60)
            ("CADRE D'ESSAI" as NSString).draw(at: CGPoint(x: 260, y: 1700), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 70), .foregroundColor: UIColor.white])
        }.pngData()
        for (type, duree) in [(TypeSeance.video360, 9.0), (.boomerang, Evenement.dureePriseCourte(.boomerang)), (.gif, Evenement.dureePriseCourte(.gif))] where partie == "tout" || partie == (type == .video360 ? "videos" : type.rawValue) {
            let film = FileManager.default.temporaryDirectory.appendingPathComponent("essai-\(type.rawValue).mov")
            try await filmer(film, duree)
            let e = try biblio.creer(nom: "Essai \(type.rawValue)", date: Date(), cadre: cadre, extensionCadre: "png", musique: nil,
                                     dureeCapture: 9, types: [type], decompte: 10)
            note(biblio.evenement(id: e.id)?.reglages.capture.compteAReboursS == 10, "\(type.rawValue) : temps avant la prise gardé")
            guard let u = await seance(e, type, film) else { note(false, "\(type.rawValue) : pas de fichier final"); continue }
            copier(u, "final-\(type.rawValue)")
            if type != .gif {
                let a = AVURLAsset(url: u), d = try await a.load(.duration).seconds
                let voulu = PlanMontage.dureeFinale(e.reglages.pourSeance(type).montage, dureePrise: duree)
                note(abs(d - voulu) < 0.5, String(format: "%@ : durée finale %.1f s, attendu %.1f s", type.rawValue, d, voulu))
                let g = AVAssetImageGenerator(asset: a)
                if let i = try? await g.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image {
                    note(i.width == 1080 && i.height == 1920, "\(type.rawValue) : image \(i.width)×\(i.height)")
                    try? UIImage(cgImage: i).jpegData(compressionQuality: 0.8)?.write(to: sortie.appendingPathComponent("image-\(type.rawValue).jpg"))
                }
            }
            await verifierEnvoi(u, type.rawValue)
            if type != .video360 {
                try await filmer(film, duree)
                let avant = biblio.sorties(de: e).count
                if let v = await seance(e, type, film, demo: true) {
                    note(biblio.sorties(de: e).count == avant && !v.path.hasPrefix(e.dossier.path), "\(type.rawValue) : démo pas gardée")
                    copier(v, "demo-\(type.rawValue)")
                    if let d = await FiligraneDemo.image(v) { try? d.write(to: sortie.appendingPathComponent("demo-image-\(type.rawValue).jpg")) } else { note(false, "\(type.rawValue) : image de démo") }
                } else { note(false, "\(type.rawValue) : démo") }
            }
        }
    }

    /// Film d'essai : une barre qui traverse l'image.
    private func filmer(_ u: URL, _ duree: Double) async throws {
        try? FileManager.default.removeItem(at: u)
        let w = try AVAssetWriter(outputURL: u, fileType: .mov)
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1080, AVVideoHeightKey: 1920])
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 1080, kCVPixelBufferHeightKey as String: 1920])
        w.add(i)
        guard w.startWriting() else { throw w.error ?? ErreurMontage.message("film d'essai") }
        w.startSession(atSourceTime: .zero)
        let ctx = CIContext(), n = Int(duree * 60)
        for k in 0..<n {
            while !i.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var b: CVPixelBuffer?
            if let p = a.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, p, &b) }
            guard let b else { throw ErreurMontage.message("film d'essai") }
            let fond = CIImage(color: CIColor(red: 0.1, green: 0.4, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920))
            let barre = CIImage(color: .yellow).cropped(to: CGRect(x: Double(k) / Double(n) * 960, y: 0, width: 120, height: 1920))
            ctx.render(barre.composited(over: fond), to: b)
            a.append(b, withPresentationTime: CMTime(value: Int64(k), timescale: 60))
        }
        i.markAsFinished()
        await w.finishWriting()
        if w.status != .completed { throw w.error ?? ErreurMontage.message("film d'essai") }
    }

    private var dernierEvenement: EvenementLocal?

    private func questionnaire() {
        let q = [Question(texte: "Ton mail ?", genre: .mail, obligatoire: true), Question(texte: "Ta note ?", genre: .note),
                 Question(texte: "Ton plat ?", genre: .choix, choix: ["Poisson", "Poulet"]), Question(texte: "", genre: .texte)]
        note(q.filter(\.valable).count == 3, "questionnaire : une question vide n'est pas posée")
        note(!q[0].accepte("") && !q[0].accepte("lea@") && q[0].accepte("lea@exemple.com") && q[1].accepte(""), "questionnaire : réponses obligatoires et adresse vérifiées")
        do {
            var p = ReglagesPhoto()
            p.questions = q
            p.retouche.fond = .couleur
            p.retouche.couleur = "#336699"
            p.retouche.beaute = 2
            let e = try biblio.creer(nom: "Essai questions", date: Date(), cadre: nil, extensionCadre: "png", musique: nil, dureeCapture: 9, types: [.photo], photo: p)
            let relu = biblio.evenement(id: e.id)
            note(relu?.reglages.questions == q && relu?.retouchePhoto.fond == .couleur && relu?.retouchePhoto.couleur == "#336699" && relu?.retouchePhoto.beaute == 2, "questions et retouches enregistrées et relues")
            try Reponses.ajouter(ReponseInvite(fichier: "a.jpeg", lignes: [.init(question: "Ton mail ?", reponse: "lea@exemple.com"), .init(question: "Ton plat ?", reponse: "Poisson; \"grillé\"")]), e.dossier)
            try Reponses.ajouter(ReponseInvite(fichier: "b.jpeg", lignes: [.init(question: "Ton mail ?", reponse: "=1+1")]), e.dossier)
            let l = Reponses.lire(e.dossier), t = Reponses.csv(l)
            note(l.count == 2 && t.components(separatedBy: "\r\n").count == 4, "questionnaire : deux réponses gardées, tableau de deux lignes")
            note(t.contains("\"Poisson; \"\"grillé\"\"\"") && t.contains("\"'=1+1\""), "questionnaire : guillemets et formules sans danger dans le tableau")
        } catch { note(false, "questionnaire : \(error.localizedDescription)") }
    }

    /// Vraies retouches sur une photo de personnes (image du site de 360 FWI).
    private func retouches() async throws {
        guard let u = URL(string: "https://360fwi972.com/media/livre-or-exemple-2.jpg"), let (d, _) = try? await URLSession.shared.data(from: u),
              let c = MontagePhoto.lire(d, pour: CGSize(width: 1200, height: 1200)) else { return note(false, "retouches : photo d'essai non reçue") }
        var fond = RetouchePhoto()
        fond.donnees = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800)).image { x in
            UIColor.systemTeal.setFill(); x.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
            UIColor.systemYellow.setFill(); x.cgContext.fillEllipse(in: CGRect(x: 60, y: 60, width: 260, height: 260))
        }.jpegData(compressionQuality: 0.9)
        for (nom, f, b) in [("couleur", RetouchePhoto.Fond.couleur, 0), ("flou", .flou, 0), ("image", .image, 0), ("beaute", .aucun, 2), ("tout", .image, 3)] {
            var r = fond
            r.fond = f
            r.beaute = b
            let t = Date(), (i, e) = Retouche.photo(c, r)
            #if targetEnvironment(simulator)
            // Le simulateur ne détoure pas les personnes : on y vérifie que la photo est gardée. Le vrai détourage est essayé à part, sur Mac.
            let bon = e == nil || f != .aucun
            #else
            let bon = e == nil
            #endif
            note(bon && i.width == c.width && i.height == c.height, "retouche \(nom) : \(e ?? "faite") (\(String(format: "%.1f", Date().timeIntervalSince(t))) s)")
            try? UIImage(cgImage: i).jpegData(compressionQuality: 0.9)?.write(to: sortie.appendingPathComponent("retouche-\(nom).jpg"))
        }
        #if !targetEnvironment(simulator)
        // Sans personne : la photo garde son décor, avec l'explication.
        if let vide = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image(actions: { x in UIColor.gray.setFill(); x.fill(CGRect(x: 0, y: 0, width: 600, height: 600)) }).cgImage {
            var r = RetouchePhoto(); r.fond = .couleur
            note(Retouche.photo(vide, r).1 != nil, "retouche sans personne : expliquée, photo gardée")
        }
        #endif
    }

    private func diaporama() async {
        guard let e = dernierEvenement else { return note(false, "diaporama : pas d'événement") }
        let d = Diaporama(e)
        await d.relire()
        let ici = biblio.sorties(de: e).count
        note(d.total >= ici && ici > 0, "diaporama : \(d.total) photo(s), dont \(ici) sur l'appareil")
        await d.suivante()
        note(d.courante != nil, "diaporama : une photo s'affiche")
    }

    private func contacts() {
        note(EnvoisClients.numero(indicatif: "+596", saisie: "0696 12 34 56") == "596696123456", "numéro de Martinique avec le 0")
        note(EnvoisClients.numero(indicatif: "+596", saisie: "+33 6 12 34 56 78") == "33612345678", "numéro déjà international")
        note(EnvoisClients.numero(indicatif: "+33", saisie: "06") == nil, "numéro incomplet refusé")
        note(EnvoisClients.mailValide("lea@exemple.com") && !EnvoisClients.mailValide("lea@exemple"), "adresses mail")
        let l = Galerie.Liens(video: "https://x/v/a/b.jpg", galerie: "https://x/g/a")
        let t = EnvoisClients.texteCourt(evenement: "Léa & Marc", liens: l, quoi: "photo")
        var c = URLComponents(string: "https://wa.me/596696123456")
        c?.queryItems = [URLQueryItem(name: "text", value: t)]
        note(URLComponents(string: c?.url?.absoluteString ?? "")?.queryItems?.first?.value == t, "message WhatsApp complet avec « & » : \(t.replacingOccurrences(of: "\n", with: " / "))")
        note(EnvoisClients.corpsMail(evenement: "Léa & Marc", liens: l, quoi: "photo").contains(l.video), "mail avec le lien")
    }
}
#endif
