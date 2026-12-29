import UIKit
import Foundation

enum SourcePrise: String, CaseIterable, Identifiable {
    case gopro
    case iphone
    case dslr
    case photo

    var id: String { rawValue }

    var titre: String {
        switch self {
        case .gopro: return "GoPro"
        case .iphone: return Appareil.nom
        case .dslr: return "DSLR"
        case .photo: return "Photothèque"
        }
    }
}

/// Une séance : compte à rebours, prise (GoPro ou iPhone), transfert, montage.
/// Vidéo 360, Photo, Boomerang ou GIF selon le type choisi (types cochés à la création de l'événement).
final class Seance: ObservableObject {
    enum Etape: Equatable {
        case preparation(String)
        /// Avant le décompte : les invités se placent, les autres sortent du cadre.
        case annonce
        case compte(Int)
        case enregistrement(Int)
        case declenchement
        /// Entre deux photos d'une bandelette : secondes restantes, photo suivante, nombre de photos.
        case entrePoses(Int, Int, Int)
        case transfert
        case montage(Double)
        case termine
        case erreur(String)
    }

    @Published var etape: Etape = .preparation("Préparation…")
    @Published var apercuVisible = false
    /// « Photo 2 sur 3 » pendant une bandelette.
    @Published var poseTexte: String?
    /// Photos déjà prises pendant cette séance (petites images sous l'aperçu).
    @Published var poses: [UIImage] = []
    /// Photo qui vient d'être prise, montrée un instant à la place de l'aperçu.
    @Published var montree: UIImage?
    /// Bouton « Photo suivante maintenant » : abrège le décompte entre deux photos.
    var passerAttente = false
    @Published var resultat: ResultatMontage?

    private func maj(_ e: Etape) async {
        await MainActor.run { self.etape = e }
    }

    func executer(evenement: EvenementLocal, type: TypeSeance = .video360, source: SourcePrise, avant: Bool = false,
                  ble: GoProBLE, wifi: GoProWiFi, camera: CameraIPhone, cameraPhoto: CameraPhoto, videoImportee: URL?, style: StylePhoto? = nil, demo: Bool = false) async {
        await MainActor.run {
            self.resultat = nil
            self.poses = []
            self.montree = nil
            self.apercuVisible = false
            self.etape = .preparation("Préparation…")
        }
        // Si l'iPhone est verrouillé pendant la séance, iOS laisse encore un peu de temps
        // pour finir la prise et le montage au lieu de tout couper.
        let tache = await MainActor.run { UIApplication.shared.beginBackgroundTask(withName: "Séance 360 FWI") }
        defer { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(tache) } }
        Occupation.prendre()
        defer { Occupation.rendre() }
        Mouchard.seanceFinie()
        Mouchard.note("Séance \(type.titre), source \(source.rawValue)")
        do {
            let res: ResultatMontage
            if type == .photo {
                res = try await seancePhoto(evenement: evenement, style: style ?? evenement.stylePhoto, source: source, avant: avant, cameraPhoto: cameraPhoto, importee: videoImportee, demo: demo)
            } else {
                let duree = type == .video360 ? max(1, evenement.reglages.capture.dureeS) : Evenement.dureePriseCourte(type)
                let prise: URL
                switch source {
                case .photo:
                    guard let v = videoImportee else { throw ErreurMontage.message("Aucune vidéo choisie.") }
                    prise = v
                case .gopro:
                    prise = try await priseGoPro(evenement: evenement, duree: duree, ble: ble, wifi: wifi)
                case .iphone:
                    prise = try await priseIPhone(evenement: evenement, duree: duree, avant: avant, camera: camera)
                case .dslr:
                    throw ErreurMontage.message("L'appareil photo fait seulement les photos.")
                }
                Mouchard.note("Prise reçue : \(((try? prise.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1_048_576) Mo")
                defer { if demo { try? FileManager.default.removeItem(at: prise) } }   // une démo ne laisse aucune image d'origine
                await maj(.montage(0))
                let montage = Montage360(evenement: evenement.reglages.pourSeance(type), dossier: evenement.dossier)
                var dernierPalier = -1
                let avancer: (Double) -> Void = { p in
                    let palier = Int(p * 10)
                    if palier != dernierPalier { dernierPalier = palier; Mouchard.note("Montage \(palier * 10) %") }
                    DispatchQueue.main.async { self.etape = .montage(type == .gif ? p * 0.8 : p) }
                }
                if type == .gif {
                    // Boomerang court monté dans un fichier temporaire, puis converti en GIF.
                    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("gif-\(UUID().uuidString).mp4")
                    defer {
                        try? FileManager.default.removeItem(at: temp)
                        try? FileManager.default.removeItem(at: temp.deletingPathExtension().appendingPathExtension("jpg"))
                    }
                    let r = try await montage.monter(source: prise, sortie: temp, progression: avancer)
                    if demo { try await FiligraneDemo.video(temp) }
                    let gif = demo ? Self.fichierDemo("gif") : evenement.prochaineSortie(type: .gif)
                    try await GifDepuisVideo.creer(video: temp, vers: gif)
                    res = ResultatMontage(video: gif, vignette: nil, imagesAller: r.imagesAller, duree: r.duree,
                                          avertissements: r.avertissements, chrono: r.chrono)
                } else {
                    let sortie = demo ? Self.fichierDemo("mp4") : evenement.prochaineSortie(type: type)
                    res = try await montage.monter(source: prise, sortie: sortie, progression: avancer)
                    if demo { try await FiligraneDemo.video(sortie) }
                }
            }
            Mouchard.note("Montage fini : \(res.video.lastPathComponent)")
            Journal.ajouter(evenement.dossier, "\(type.titre) faite : \(res.video.lastPathComponent) (\(source.rawValue)\(avant ? ", caméra avant" : ""))" + (res.avertissements.isEmpty ? "" : " · remarques : " + res.avertissements.joined(separator: " / ")))
            await MainActor.run {
                self.resultat = res
                Mouchard.note("Écran du résultat demandé")
                self.etape = .termine
                if demo { return }
                EnvoisEnAttente.partage.relancer()
                if type == .photo && Impression.partage.automatique { Impression.partage.imprimer(res.video) }
                Mouchard.note("Envoi relancé")
            }
        } catch is CancellationError {
            Journal.ajouter(evenement.dossier, "Séance arrêtée avant la fin")
        } catch {
            Journal.ajouter(evenement.dossier, "Séance ratée : \(error.localizedDescription)")
            await maj(.erreur(error.localizedDescription))
        }
    }

    private static func fichierDemo(_ e: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString).\(e)") }

    // MARK: - Photo

    private func seancePhoto(evenement: EvenementLocal, style: StylePhoto, source: SourcePrise, avant: Bool,
                             cameraPhoto: CameraPhoto, importee: URL?, demo: Bool = false) async throws -> ResultatMontage {
        let t0 = Date()
        var style = style
        let format = style.format
        if demo { style.decor.texte = FiligraneDemo.texte; style.decor.sousTexte = "" }
        var photos: [Data] = []
        if source == .photo {
            // Photothèque : la même photo remplit chaque emplacement de la bandelette.
            guard let u = importee else { throw ErreurMontage.message("Aucune photo choisie.") }
            let d = try Data(contentsOf: u)
            photos = Array(repeating: d, count: format.poses)
        } else if source == .dslr {
            photos = try await photosDSLR(evenement: evenement, style: style, demo: demo)
        } else {
            await maj(.preparation("Ouverture de l'appareil photo…"))
            cameraPhoto.filtrer(style.filtre, style.retouche)
            try await cameraPhoto.preparer(avant: avant)
            await MainActor.run { self.apercuVisible = true }
            defer { cameraPhoto.arreter() }
            for i in 0..<format.poses {
                let texte = format.poses > 1 ? "Photo \(i + 1) sur \(format.poses)" : nil
                await MainActor.run { self.poseTexte = texte }
                if i == 0 {
                    try await compteARebours(evenement)
                } else {
                    try await attenteEntrePoses(prochaine: i + 1, total: format.poses)
                }
                await maj(.declenchement)
                let d = try await cameraPhoto.prendre()
                photos.append(d)
                if !demo { try? d.write(to: evenement.nouvellePrise(extension: "jpg")) }   // photo brute gardée, comme les prises vidéo
                await montrer(d, numero: i, style: style)
            }
            await MainActor.run {
                self.apercuVisible = false
                self.poseTexte = nil
            }
        }
        await maj(.montage(0.5))
        let sortie = demo ? Self.fichierDemo("jpg") : evenement.prochaineSortie(type: .photo)
        let lot = photos, final = style
        let remarques = try await Task.detached(priority: .userInitiated) {
            let l = try MontagePhoto.composer(photos: lot, style: final, vers: sortie)
            if demo { try FiligraneDemo.photo(sortie) }
            return l
        }.value
        return ResultatMontage(video: sortie, vignette: nil, imagesAller: 1, duree: 0, avertissements: remarques,
                               chrono: Date().timeIntervalSince(t0))
    }

    /// Montre la photo qui vient d'être prise, puis la garde en petit sous l'aperçu.
    private func montrer(_ d: Data, numero: Int, style: StylePhoto) async {
        let zone = style.format.emplacements(style.decor)[numero]
        let filtre = style.filtre, retouche = style.retouche
        let i = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let e = min(1, 700 / max(zone.width, zone.height))
            guard let c = MontagePhoto.lire(d, pour: CGSize(width: zone.width * e, height: zone.height * e)) else { return nil }
            return UIImage(cgImage: filtre.appliquer(Retouche.photo(c, retouche).0))
        }.value
        guard let i else { return }
        await MainActor.run {
            self.poses.append(i)
            self.montree = i
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.montree === i { self.montree = nil } }
        }
    }

    // MARK: - DSLR

    private func photosDSLR(evenement: EvenementLocal, style: StylePhoto, demo: Bool) async throws -> [Data] {
        let format = style.format
        let dslr = await AppareilPhotoUSB.partage
        let parBouton = UserDefaults.standard.bool(forKey: "dslrBouton")
        await maj(.preparation("L'appareil photo se prépare…"))
        try await dslr.preparer()
        do {
            var photos: [Data] = []
            for i in 0..<format.poses {
                await dslr.demarrerApercu()
                let texte = format.poses > 1 ? "Photo \(i + 1) sur \(format.poses)" : nil
                await MainActor.run { self.poseTexte = texte; self.apercuVisible = true }
                let d: Data
                if parBouton {
                    await maj(.preparation((texte.map { $0 + " : a" } ?? "A") + "ppuie sur le bouton de l'appareil"))
                    d = try await dslr.attendreBouton()
                } else {
                    if i == 0 {
                        // La mise au point se fait pendant la dernière seconde.
                        try await compteARebours(evenement) { await dslr.viser() }
                    } else {
                        try await attenteEntrePoses(prochaine: i + 1, total: format.poses)
                    }
                    await maj(.declenchement)
                    d = try await dslr.prendre()
                }
                photos.append(d)
                if !demo { try? d.write(to: evenement.nouvellePrise(extension: "jpg")) }   // photo d'origine gardée
                await montrer(d, numero: i, style: style)
            }
            await dslr.arreterApercu()
            await MainActor.run { self.apercuVisible = false; self.poseTexte = nil }
            return photos
        } catch {
            await dslr.arreterApercu()
            await MainActor.run { self.apercuVisible = false; self.poseTexte = nil }
            throw error
        }
    }

    // MARK: - GoPro

    private func priseGoPro(evenement: EvenementLocal, duree: Double, ble: GoProBLE, wifi: GoProWiFi) async throws -> URL {
        await maj(.preparation("La GoPro se prépare…"))
        let avant = Set((try? await wifi.medias()) ?? [])
        try? await ble.modeVideo()
        try await compteARebours(evenement)
        try await ble.lancerEnregistrement()
        do {
            try await chrono(duree)
        } catch {
            try? await ble.stopperEnregistrement()
            throw error
        }
        try await ble.stopperEnregistrement()
        await maj(.transfert)
        let media = try await wifi.attendreNouvelleVideo(avant: avant)
        let destination = evenement.nouvellePrise(extension: "mp4")
        try await wifi.telecharger(media, vers: destination)
        return destination
    }

    // MARK: - iPhone

    private func priseIPhone(evenement: EvenementLocal, duree: Double, avant: Bool, camera: CameraIPhone) async throws -> URL {
        await maj(.preparation("Ouverture de la caméra…"))
        try await camera.preparer(cadenceVoulue: evenement.reglages.capture.fpsConseille, avant: avant)
        await MainActor.run { self.apercuVisible = true }
        try await compteARebours(evenement)
        let destination = evenement.nouvellePrise(extension: "mov")
        async let fichier = camera.enregistrer(duree: duree, vers: destination)
        try await chrono(duree)
        let url = try await fichier
        await MainActor.run { self.apercuVisible = false }
        camera.arreter()
        return url
    }

    // MARK: - Temps

    private func compteARebours(_ evenement: EvenementLocal, derniereSeconde: (() async -> Void)? = nil) async throws {
        let n = Int(evenement.reglages.capture.compteAReboursS.rounded())
        if evenement.reglages.capture.annonce {
            await maj(.annonce)
            try await Task.sleep(nanoseconds: 3_000_000_000)
        }
        guard n > 0 else { return }
        for i in stride(from: n, through: 1, by: -1) {
            await maj(.compte(i))
            let fin = Date().addingTimeInterval(1)
            if i == 1, let derniereSeconde { await derniereSeconde() }
            let reste = fin.timeIntervalSinceNow
            if reste > 0 { try await Task.sleep(nanoseconds: UInt64(reste * 1_000_000_000)) }
        }
    }

    /// Décompte entre deux photos d'une bandelette ; le bouton « Photo suivante maintenant » l'abrège.
    private func attenteEntrePoses(prochaine: Int, total: Int) async throws {
        passerAttente = false
        let fin = Date().addingTimeInterval(Double(FormatPhoto.entrePoses))
        while !passerAttente {
            let reste = fin.timeIntervalSinceNow
            if reste <= 0 { break }
            await maj(.entrePoses(Int(reste.rounded(.up)), prochaine, total))
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        passerAttente = false
    }

    private func chrono(_ duree: Double) async throws {
        let debut = Date()
        while true {
            let ecoule = Date().timeIntervalSince(debut)
            if ecoule >= duree { break }
            await maj(.enregistrement(Int((duree - ecoule).rounded(.up))))
            try await Task.sleep(nanoseconds: UInt64(min(0.25, duree - ecoule) * 1_000_000_000))
        }
    }
}
