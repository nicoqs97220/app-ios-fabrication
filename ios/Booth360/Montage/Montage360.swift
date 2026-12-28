import AVFoundation
import CoreImage
import UIKit

// Montage 360 sur l'iPhone : même résultat que montage/montage360.py sur le PC.
//   1. segments de vitesse (normal -> ralenti -> normal), cadrés en 9:16 ;
//   2. boomerang : la même chose exactement à l'envers ;
//   3. cadre PNG transparent par-dessus toute la vidéo ;
//   4. musique continue (non inversée) avec fondus, son de la prise supprimé.
// Tout passe par AVFoundation et Core Image (encodeur matériel de l'iPhone), sans FFmpeg.

struct ResultatMontage {
    let video: URL
    let vignette: URL?
    let imagesAller: Int
    let duree: Double
    let avertissements: [String]
    let chrono: Double
}

enum ErreurMontage: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

struct PlanSegment: Equatable {
    let debut: Double
    let fin: Double
    let vitesse: Double
}

enum PlanMontage {
    /// Transforme les segments du réglage en intervalles (début, fin, vitesse) de la prise.
    /// Copie fidèle de calculer_segments() dans montage360.py.
    static func segments(_ m: ReglagesMontage, dureeSource: Double) throws -> (segments: [PlanSegment], avertissements: [String]) {
        var avertissements: [String] = []
        let debut = m.debutS
        if debut >= dureeSource {
            throw ErreurMontage.message(String(format: "Le début (%.2f s) dépasse la durée de la prise (%.2f s).", debut, dureeSource))
        }
        var t = debut
        var res: [PlanSegment] = []
        for (i, sg) in m.segments.enumerated() {
            let n = i + 1
            guard sg.vitesse > 0 else { throw ErreurMontage.message("Segment \(n) : la vitesse doit être positive.") }
            if t >= dureeSource - 1e-6 {
                avertissements.append("Segment \(n) ignoré : la prise est trop courte.")
                continue
            }
            var d: Double
            switch sg.dureeS {
            case .reste: d = dureeSource - t
            case .secondes(let s): d = s
            }
            if t + d > dureeSource + 1e-6 {
                avertissements.append(String(format: "Segment %d raccourci : %.2f s demandées, %.2f s disponibles.", n, d, dureeSource - t))
                d = dureeSource - t
            }
            if d <= 0 { continue }
            res.append(PlanSegment(debut: t, fin: t + d, vitesse: sg.vitesse))
            t += d
        }
        if res.isEmpty { throw ErreurMontage.message("Aucun segment utilisable.") }
        let reste = dureeSource - t
        if reste > 0.05 {
            avertissements.append(String(format: "%.2f s de prise non utilisées à la fin.", reste))
        }
        return (res, avertissements)
    }
}

final class Montage360 {
    /// Taille des morceaux inversés : 30 images en 4:2:0 ≈ 93 Mo de mémoire.
    static let imagesParMorceau = 30

    static let formatPCM: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    static let formatLecture: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    ]

    static let couleurs709: [String: Any] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    private let reglages: Evenement
    private let dossier: URL
    private let largeur: Int
    private let hauteur: Int
    private let fps: Int
    private let contexte = CIContext(options: [.cacheIntermediates: false])
    private let espace709 = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()

    init(evenement: Evenement, dossier: URL) {
        reglages = evenement
        self.dossier = dossier
        largeur = max(2, Int((evenement.sortie.largeur / 2).rounded()) * 2)
        hauteur = max(2, Int((evenement.sortie.hauteur / 2).rounded()) * 2)
        fps = max(1, Int(evenement.sortie.fps.rounded()))
    }

    /// Débit moyen de la vidéo finale. « moyenne » ≈ fichiers de Touchpix en MQ (7 à 11 Mbit/s).
    private var debitFinal: Int {
        switch reglages.sortie.qualite {
        case "haute": return 13_000_000
        case "legere": return 4_500_000
        default: return 9_000_000
        }
    }

    // MARK: - Programme principal

    /// `progression` reçoit une valeur de 0 à 1, depuis une file de fond.
    func monter(source: URL, sortie: URL, progression: @escaping (Double) -> Void) async throws -> ResultatMontage {
        let t0 = Date()
        let asset = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let piste = try await asset.loadTracks(withMediaType: .video).first else {
            throw ErreurMontage.message("La prise ne contient pas de vidéo.")
        }
        let (taille, transfo, fpsSource, plage) = try await piste.load(.naturalSize, .preferredTransform, .nominalFrameRate, .timeRange)
        let dureeSource = plage.duration.seconds
        guard dureeSource > 0 else { throw ErreurMontage.message("La prise est vide.") }

        let plan = try PlanMontage.segments(reglages.montage, dureeSource: dureeSource)
        var avertissements = plan.avertissements
        for s in plan.segments where Double(fpsSource) * s.vitesse < Double(fps) - 0.5 {
            avertissements.append(String(
                format: "Segment %.2f-%.2f s à ×%g : la prise est à %.0f i/s, il faudrait au moins %.0f i/s pour un ralenti fluide.",
                s.debut, s.fin, 1 / s.vitesse, Double(fpsSource), Double(fps) / s.vitesse))
        }
        let rotation = Int(reglages.cadrage.rotationCamera.rounded())
        if ![0, 90, 180, 270].contains(((rotation % 360) + 360) % 360) {
            avertissements.append("rotation_camera doit valoir 0, 90, 180 ou 270 : réglage ignoré.")
        }
        if reglages.musique?.volume ?? 1 > 1 {
            avertissements.append("Volume de musique limité à 1 sur l'iPhone.")
        }
        let (cadre, alerteCadre) = try chargerCadre()
        if let alerteCadre { avertissements.append(alerteCadre) }

        let dossierSortie = sortie.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dossierSortie, withIntermediateDirectories: true)
        let temp = dossierSortie.appendingPathComponent(".montage360-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        // 1. Aller : segments de vitesse + cadrage 9:16, fichier intermédiaire sans son.
        let (compo, pisteCompo, dureeAller) = try construireComposition(piste: piste, plage: plage, segments: plan.segments)
        let vc = compositionVideo(piste: pisteCompo, duree: dureeAller, taille: taille, transfo: transfo)
        let aller = temp.appendingPathComponent("aller.mov")
        let attendu = max(1, Int((dureeAller.seconds * Double(fps)).rounded(.up)))
        let nbAller = try await surFileDeFond { () throws -> Int in
            try self.rendreAller(compo: compo, piste: pisteCompo, vc: vc, vers: aller, attendu: attendu) { p in
                progression(p * 0.4)
            }
        }
        guard nbAller > 0 else { throw ErreurMontage.message("Le montage n'a produit aucune image.") }

        // 2. Final : aller + retour, cadre, musique.
        let boomerang = reglages.montage.boomerang
        let tours = max(1, reglages.montage.repetitions)
        let nbTotal = (boomerang ? nbAller * 2 : nbAller) * tours
        let duree = Double(nbTotal) / Double(fps)
        let son = try await preparerSon(duree: duree)
        let assetAller = AVURLAsset(url: aller)
        guard let pisteAller = try await assetAller.loadTracks(withMediaType: .video).first else {
            throw ErreurMontage.message("Fichier intermédiaire illisible.")
        }
        try? FileManager.default.removeItem(at: sortie)
        try await surFileDeFond { () throws -> Void in
            let images = SourceRepetee(tours: tours) {
                SourceImages(asset: assetAller, piste: pisteAller, fps: self.fps, boomerang: boomerang)
            }
            try self.rendreFinal(images: images, total: nbTotal, cadre: cadre, son: son, vers: sortie) { p in
                progression(0.4 + p * 0.6)
            }
        }

        Mouchard.note("Rendu final écrit")
        let vignette = try? await creerVignette(video: sortie, instant: Double(nbAller) / Double(fps) * 0.5)
        Mouchard.note("Vignette faite")
        progression(1)
        return ResultatMontage(video: sortie, vignette: vignette, imagesAller: nbAller, duree: duree,
                               avertissements: avertissements, chrono: Date().timeIntervalSince(t0))
    }

    // MARK: - Composition

    private func construireComposition(piste: AVAssetTrack, plage: CMTimeRange, segments: [PlanSegment])
        throws -> (AVMutableComposition, AVMutableCompositionTrack, CMTime) {
        let compo = AVMutableComposition()
        guard let pc = compo.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ErreurMontage.message("Composition impossible.")
        }
        let echelle: CMTimeScale = 60000
        var curseur = CMTime.zero
        for s in segments {
            let debut = plage.start + CMTime(seconds: s.debut, preferredTimescale: echelle)
            let fin = CMTimeMinimum(plage.start + CMTime(seconds: s.fin, preferredTimescale: echelle), plage.end)
            guard fin > debut else { continue }
            let duree = fin - debut
            try pc.insertTimeRange(CMTimeRange(start: debut, duration: duree), of: piste, at: curseur)
            if abs(s.vitesse - 1) > 1e-6 {
                let cible = CMTime(seconds: duree.seconds / s.vitesse, preferredTimescale: echelle)
                pc.scaleTimeRange(CMTimeRange(start: curseur, duration: duree), toDuration: cible)
                curseur = curseur + cible
            } else {
                curseur = curseur + duree
            }
        }
        return (compo, pc, curseur)
    }

    private func compositionVideo(piste: AVMutableCompositionTrack, duree: CMTime, taille: CGSize, transfo: CGAffineTransform)
        -> AVMutableVideoComposition {
        let rendu = CGSize(width: largeur, height: hauteur)
        let vc = AVMutableVideoComposition()
        vc.renderSize = rendu
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duree)
        let couche = AVMutableVideoCompositionLayerInstruction(assetTrack: piste)
        couche.setTransform(Self.transformCadrage(taille: taille, transfo: transfo, cadrage: reglages.cadrage, rendu: rendu), at: .zero)
        instruction.layerInstructions = [couche]
        vc.instructions = [instruction]
        return vc
    }

    /// Orientation enregistrée par la caméra, rotation supplémentaire, puis remplissage 9:16
    /// avec zoom et décalage (même logique que chaine_cadrage() dans montage360.py).
    static func transformCadrage(taille: CGSize, transfo: CGAffineTransform, cadrage: ReglagesCadrage, rendu: CGSize) -> CGAffineTransform {
        var t = transfo
        var r = CGRect(origin: .zero, size: taille).applying(t)
        t = t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
        var w = abs(r.width)
        var h = abs(r.height)

        let rot = ((Int(cadrage.rotationCamera.rounded()) % 360) + 360) % 360
        if rot == 90 || rot == 180 || rot == 270 {
            let rotation = CGAffineTransform(rotationAngle: CGFloat(rot) * .pi / 180)
            r = CGRect(x: 0, y: 0, width: w, height: h).applying(rotation)
            t = t.concatenating(rotation).concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
            w = abs(r.width)
            h = abs(r.height)
        }

        let zoom = max(1, CGFloat(cadrage.zoom))
        let s = max(rendu.width / w, rendu.height / h) * zoom
        let dx = CGFloat(min(1, max(-1, cadrage.decalageX)))
        let dy = CGFloat(min(1, max(-1, cadrage.decalageY)))
        let x = -(w * s - rendu.width) / 2 * (1 + dx)
        let y = -(h * s - rendu.height) / 2 * (1 + dy)
        return t.concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: x, y: y))
    }

    // MARK: - Étape 1 : aller

    private func rendreAller(compo: AVComposition, piste: AVCompositionTrack, vc: AVVideoComposition, vers url: URL,
                             attendu: Int, progression: (Double) -> Void) throws -> Int {
        let lecteur = try AVAssetReader(asset: compo)
        let sortieLecture = AVAssetReaderVideoCompositionOutput(videoTracks: [piste], videoSettings: Self.formatLecture)
        sortieLecture.videoComposition = vc
        sortieLecture.alwaysCopiesSampleData = false
        guard lecteur.canAdd(sortieLecture) else { throw ErreurMontage.message("Lecture de la prise impossible.") }
        lecteur.add(sortieLecture)

        // Intermédiaire quasi sans perte, image clé toutes les 15 images, sans images B :
        // la lecture à l'envers par morceaux reste exacte et rapide.
        let (ecrivain, entree, adaptateur) = try creerEcrivainVideo(url: url, type: .mov, debit: 40_000_000,
                                                                    intervalleCle: 15, imagesB: false, bgra: false)
        guard lecteur.startReading() else {
            throw ErreurMontage.message("Lecture impossible : \(lecteur.error?.localizedDescription ?? "erreur inconnue")")
        }
        guard ecrivain.startWriting() else {
            throw ErreurMontage.message("Écriture impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
        }
        ecrivain.startSession(atSourceTime: .zero)

        var n = 0
        var fini = false
        var derniere: CVImageBuffer?
        func ecrire(_ image: CVImageBuffer) throws {
            try attendrePret(entree, ecrivain)
            let instant = CMTime(value: CMTimeValue(n), timescale: CMTimeScale(fps))
            guard adaptateur.append(image, withPresentationTime: instant) else {
                throw ErreurMontage.message("Écriture impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
            }
            n += 1
            if n % 10 == 0 { progression(min(1, Double(n) / Double(attendu))) }
        }
        while !fini {
            try autoreleasepool {
                guard let tampon = sortieLecture.copyNextSampleBuffer() else { fini = true; return }
                guard let image = CMSampleBufferGetImageBuffer(tampon) else { return }
                // Prise à 30 i/s au ralenti : le lecteur ne redonne pas les images qui se répètent. On tient la
                // précédente jusqu'à l'instant de la nouvelle, sinon le ralenti disparaît (essai du 28/12/2026).
                let t = CMSampleBufferGetPresentationTimeStamp(tampon)
                if let d = derniere, t.isNumeric {
                    let rang = min(attendu, Int((t.seconds * Double(fps)).rounded()))
                    while n < rang { try ecrire(d) }
                }
                try ecrire(image)
                derniere = image
            }
        }
        if let d = derniere, lecteur.status == .completed { while n < attendu { try ecrire(d) } }
        if lecteur.status == .failed {
            ecrivain.cancelWriting()
            throw ErreurMontage.message("Lecture interrompue : \(lecteur.error?.localizedDescription ?? "erreur inconnue")")
        }
        entree.markAsFinished()
        try terminer(ecrivain)
        return n
    }

    // MARK: - Étape 2 : final

    private func rendreFinal(images: SourceRepetee, total: Int, cadre: CIImage?, son: SourceSon,
                             vers url: URL, progression: (Double) -> Void) throws {
        let (ecrivain, entreeVideo, adaptateur) = try creerEcrivainVideo(url: url, type: .mp4, debit: debitFinal,
                                                                         intervalleCle: fps * 2, imagesB: true, bgra: true)
        ecrivain.shouldOptimizeForNetworkUse = true  // équivalent de +faststart : lecture immédiate en ligne

        let entreeSon = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000,
        ])
        entreeSon.expectsMediaDataInRealTime = false
        guard ecrivain.canAdd(entreeSon) else { throw ErreurMontage.message("Piste son impossible.") }
        ecrivain.add(entreeSon)

        guard ecrivain.startWriting() else {
            throw ErreurMontage.message("Écriture impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
        }
        ecrivain.startSession(atSourceTime: .zero)
        try son.demarrer()
        guard let reserve = adaptateur.pixelBufferPool else { throw ErreurMontage.message("Mémoire vidéo indisponible.") }
        let zone = CGRect(x: 0, y: 0, width: largeur, height: hauteur)

        var prochaineImage = try images.suivante()
        var index = 0
        var prochainSon = son.suivant()
        var imagesFinies = prochaineImage == nil
        var sonFini = prochainSon == nil
        if imagesFinies { entreeVideo.markAsFinished() }
        if sonFini { entreeSon.markAsFinished() }

        // Les deux pistes avancent ensemble (moins d'une seconde d'écart),
        // sinon l'écrivain attendrait l'une pendant qu'on remplit l'autre.
        while !(imagesFinies && sonFini) {
          // Objets temporaires d'AVFoundation et Core Image libérés à chaque tour : sans ça, la mémoire
          // montait de ~550 Mo par tranche de 10 % jusqu'à la fermeture de l'app par iOS (18/12/2026).
          try autoreleasepool {
            if ecrivain.status == .failed {
                throw ErreurMontage.message("Écriture impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
            }
            var avance = false
            let tImage = imagesFinies ? Double.infinity : Double(index) / Double(fps)
            let tSon = prochainSon.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? Double.infinity

            if !imagesFinies, entreeVideo.isReadyForMoreMediaData, sonFini || tImage <= tSon + 1.0,
               let source = prochaineImage {
                var tamponSortie: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, reserve, &tamponSortie)
                guard let pb = tamponSortie else { throw ErreurMontage.message("Mémoire vidéo saturée.") }
                var image = CIImage(cvPixelBuffer: source)
                if let cadre { image = cadre.composited(over: image) }
                contexte.render(image, to: pb, bounds: zone, colorSpace: espace709)
                let instant = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
                guard adaptateur.append(pb, withPresentationTime: instant) else {
                    throw ErreurMontage.message("Écriture impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
                }
                index += 1
                if index % 10 == 0 { progression(min(1, Double(index) / Double(max(1, total)))) }
                prochaineImage = try images.suivante()
                if prochaineImage == nil {
                    imagesFinies = true
                    entreeVideo.markAsFinished()
                }
                avance = true
            }

            if !sonFini, let tampon = prochainSon, entreeSon.isReadyForMoreMediaData, imagesFinies || tSon <= tImage + 1.0 {
                guard entreeSon.append(tampon) else {
                    throw ErreurMontage.message("Écriture du son impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
                }
                prochainSon = son.suivant()
                if prochainSon == nil {
                    sonFini = true
                    entreeSon.markAsFinished()
                }
                avance = true
            }

            if !avance { Thread.sleep(forTimeInterval: 0.002) }
          }
        }
        try terminer(ecrivain)
    }

    // MARK: - Cadre et musique

    private func chargerCadre() throws -> (CIImage?, String?) {
        guard let nom = reglages.cadre, !nom.isEmpty else { return (nil, nil) }
        let url = dossier.appendingPathComponent(nom)
        guard let image = CIImage(contentsOf: url) else {
            throw ErreurMontage.message("Cadre introuvable ou illisible : \(nom)")
        }
        let e = image.extent
        guard e.width > 0, e.height > 0 else { throw ErreurMontage.message("Cadre vide : \(nom)") }
        var alerte: String?
        if abs(e.width / e.height - CGFloat(largeur) / CGFloat(hauteur)) > 0.01 {
            alerte = "Le cadre fait \(Int(e.width))×\(Int(e.height)) : il est étiré en \(largeur)×\(hauteur). Prépare-le en \(largeur)×\(hauteur)."
        }
        let ajuste = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: CGFloat(largeur) / e.width, y: CGFloat(hauteur) / e.height)))
        return (ajuste, alerte)
    }

    private func preparerSon(duree: Double) async throws -> SourceSon {
        guard let m = reglages.musique, let fichier = m.fichier, !fichier.isEmpty else {
            // Piste muette : certaines messageries refusent les vidéos sans son.
            return try SonMuet(duree: duree)
        }
        let url = dossier.appendingPathComponent(fichier)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ErreurMontage.message("Musique introuvable : \(fichier)")
        }
        let asset = AVURLAsset(url: url)
        guard let pisteMusique = try await asset.loadTracks(withMediaType: .audio).first else {
            throw ErreurMontage.message("Le fichier musique ne contient pas de son.")
        }
        let dureeMusique = try await asset.load(.duration)

        // Musique bouclée si elle est plus courte que la vidéo (comme -stream_loop sur le PC).
        let compo = AVMutableComposition()
        guard let p = compo.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ErreurMontage.message("Composition du son impossible.")
        }
        let echelle: CMTimeScale = 44100
        let cible = CMTime(seconds: duree, preferredTimescale: echelle)
        var depart = CMTime(seconds: max(0, m.debutS), preferredTimescale: echelle)
        if depart >= dureeMusique { depart = .zero }
        var curseur = CMTime.zero
        var tours = 0
        while curseur < cible && tours < 500 {
            let dispo = dureeMusique - depart
            guard dispo > CMTime(value: 441, timescale: echelle) else { break }
            let morceau = CMTimeMinimum(dispo, cible - curseur)
            try p.insertTimeRange(CMTimeRange(start: depart, duration: morceau), of: pisteMusique, at: curseur)
            curseur = curseur + morceau
            depart = .zero
            tours += 1
        }

        let volume = Float(min(1, max(0, m.volume)))
        let fonduFin = min(max(0, m.fonduFinS), duree)
        let fonduDebut = min(max(0, m.fonduDebutS), max(0, duree - fonduFin))
        let parametres = AVMutableAudioMixInputParameters(track: p)
        if fonduDebut > 0 {
            parametres.setVolumeRamp(fromStartVolume: 0, toEndVolume: volume,
                                     timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: fonduDebut, preferredTimescale: echelle)))
        } else {
            parametres.setVolume(volume, at: .zero)
        }
        if fonduFin > 0 {
            parametres.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0,
                                     timeRange: CMTimeRange(start: CMTime(seconds: duree - fonduFin, preferredTimescale: echelle),
                                                            duration: CMTime(seconds: fonduFin, preferredTimescale: echelle)))
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parametres]
        return try SonMusique(compo: compo, piste: p, mix: mix, duree: cible)
    }

    // MARK: - Vignette

    private func creerVignette(video: URL, instant: Double) async throws -> URL {
        let generateur = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generateur.appliesPreferredTrackTransform = true
        generateur.maximumSize = CGSize(width: 540, height: 960)
        let (image, _) = try await generateur.image(at: CMTime(seconds: instant, preferredTimescale: 600))
        guard let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.8) else {
            throw ErreurMontage.message("Vignette impossible.")
        }
        let dest = video.deletingPathExtension().appendingPathExtension("jpg")
        try data.write(to: dest)
        return dest
    }

    // MARK: - Outils

    private func creerEcrivainVideo(url: URL, type: AVFileType, debit: Int, intervalleCle: Int, imagesB: Bool, bgra: Bool)
        throws -> (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInputPixelBufferAdaptor) {
        let ecrivain = try AVAssetWriter(outputURL: url, fileType: type)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: debit,
            AVVideoMaxKeyFrameIntervalKey: intervalleCle,
            AVVideoAllowFrameReorderingKey: imagesB,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoExpectedSourceFrameRateKey: fps,
        ]
        let reglagesVideo: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: largeur,
            AVVideoHeightKey: hauteur,
            AVVideoColorPropertiesKey: Self.couleurs709,
            AVVideoCompressionPropertiesKey: compression,
        ]
        let entree = AVAssetWriterInput(mediaType: .video, outputSettings: reglagesVideo)
        entree.expectsMediaDataInRealTime = false
        guard ecrivain.canAdd(entree) else { throw ErreurMontage.message("Encodeur vidéo indisponible.") }
        ecrivain.add(entree)
        var attributs: [String: Any]?
        if bgra {
            attributs = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: largeur,
                kCVPixelBufferHeightKey as String: hauteur,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
        }
        let adaptateur = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: entree, sourcePixelBufferAttributes: attributs)
        return (ecrivain, entree, adaptateur)
    }

    private func attendrePret(_ entree: AVAssetWriterInput, _ ecrivain: AVAssetWriter) throws {
        while !entree.isReadyForMoreMediaData {
            if ecrivain.status == .failed {
                throw ErreurMontage.message("Écriture impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private func terminer(_ ecrivain: AVAssetWriter) throws {
        let fini = DispatchSemaphore(value: 0)
        ecrivain.finishWriting { fini.signal() }
        fini.wait()
        guard ecrivain.status == .completed else {
            throw ErreurMontage.message("Fin d'écriture impossible : \(ecrivain.error?.localizedDescription ?? "erreur inconnue")")
        }
    }

    private func surFileDeFond<T>(_ travail: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (suite: CheckedContinuation<T, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    suite.resume(returning: try travail())
                } catch {
                    suite.resume(throwing: error)
                }
            }
        }
    }
}

// MARK: - Images de l'aller puis du retour

/// Rejoue les images de l'aller-retour plusieurs fois (boomerang de séance).
final class SourceRepetee {
    private let fabrique: () -> SourceImages
    private var restants: Int
    private var courante: SourceImages

    init(tours: Int, fabrique: @escaping () -> SourceImages) {
        self.fabrique = fabrique
        restants = max(1, tours)
        courante = fabrique()
    }

    func suivante() throws -> CVPixelBuffer? {
        while true {
            if let image = try courante.suivante() { return image }
            restants -= 1
            if restants <= 0 { return nil }
            courante = fabrique()
        }
    }
}

/// Donne les images dans l'ordre final : l'aller, puis l'aller lu à l'envers par morceaux
/// de 30 images (l'image du demi-tour apparaît deux fois, comme sur Touchpix et sur le PC).
final class SourceImages {
    private let asset: AVAsset
    private let piste: AVAssetTrack
    private let fps: Int
    private let boomerang: Bool

    private var lecteurAller: AVAssetReader?
    private var sortieAller: AVAssetReaderTrackOutput?
    private var allerOuvert = false
    private var allerLues = 0
    private var phaseRetour = false
    private var finMorceau = 0
    private var pile: [CVPixelBuffer] = []

    init(asset: AVAsset, piste: AVAssetTrack, fps: Int, boomerang: Bool) {
        self.asset = asset
        self.piste = piste
        self.fps = fps
        self.boomerang = boomerang
    }

    func suivante() throws -> CVPixelBuffer? {
        if !phaseRetour {
            if !allerOuvert { try ouvrirAller() }
            if let tampon = sortieAller?.copyNextSampleBuffer(), let image = CMSampleBufferGetImageBuffer(tampon) {
                allerLues += 1
                return image
            }
            if lecteurAller?.status == .failed {
                throw ErreurMontage.message("Relecture de l'aller impossible : \(lecteurAller?.error?.localizedDescription ?? "")")
            }
            lecteurAller = nil
            sortieAller = nil
            guard boomerang else { return nil }
            phaseRetour = true
            finMorceau = allerLues
        }
        while pile.isEmpty {
            guard finMorceau > 0 else { return nil }
            let debut = max(0, finMorceau - Montage360.imagesParMorceau)
            pile = try lireMorceau(debut: debut, fin: finMorceau)
            finMorceau = debut
        }
        return pile.popLast()
    }

    private func ouvrirAller() throws {
        let lecteur = try AVAssetReader(asset: asset)
        let sortie = AVAssetReaderTrackOutput(track: piste, outputSettings: Montage360.formatLecture)
        sortie.alwaysCopiesSampleData = false
        guard lecteur.canAdd(sortie) else { throw ErreurMontage.message("Relecture de l'aller impossible.") }
        lecteur.add(sortie)
        guard lecteur.startReading() else {
            throw ErreurMontage.message("Relecture de l'aller impossible : \(lecteur.error?.localizedDescription ?? "")")
        }
        lecteurAller = lecteur
        sortieAller = sortie
        allerOuvert = true
    }

    /// Images [debut, fin[ de l'aller, dans l'ordre de lecture.
    private func lireMorceau(debut: Int, fin: Int) throws -> [CVPixelBuffer] {
        let lecteur = try AVAssetReader(asset: asset)
        let sortie = AVAssetReaderTrackOutput(track: piste, outputSettings: Montage360.formatLecture)
        sortie.alwaysCopiesSampleData = true  // on garde 30 images en mémoire
        guard lecteur.canAdd(sortie) else { throw ErreurMontage.message("Lecture à l'envers impossible.") }
        lecteur.add(sortie)
        // Une demi-image avant chaque borne : aucune erreur d'arrondi possible.
        let demi = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
        let depart = CMTimeMaximum(.zero, CMTime(value: CMTimeValue(debut), timescale: CMTimeScale(fps)) - demi)
        let arrivee = CMTime(value: CMTimeValue(fin), timescale: CMTimeScale(fps)) - demi
        lecteur.timeRange = CMTimeRange(start: depart, end: arrivee)
        guard lecteur.startReading() else {
            throw ErreurMontage.message("Lecture à l'envers impossible : \(lecteur.error?.localizedDescription ?? "")")
        }
        var res: [CVPixelBuffer] = []
        var dernier = -1
        var fini = false
        while !fini {
            autoreleasepool {
                guard let tampon = sortie.copyNextSampleBuffer() else { fini = true; return }
                let pts = CMSampleBufferGetPresentationTimeStamp(tampon)
                guard pts.isValid, let image = CMSampleBufferGetImageBuffer(tampon) else { return }
                let idx = Int((pts.seconds * Double(fps)).rounded())
                if idx >= fin { fini = true; return }
                guard idx >= debut else { return }
                // Le lecteur rend aussi la fin de l'image d'avant, datée de la borne : la vraie image la remplace.
                // Sinon une image était doublée à chaque morceau, et le retour durait trop longtemps (28/12/2026).
                if idx == dernier { res[res.count - 1] = image } else { res.append(image) }
                dernier = idx
            }
        }
        if lecteur.status == .failed {
            throw ErreurMontage.message("Lecture à l'envers interrompue : \(lecteur.error?.localizedDescription ?? "")")
        }
        lecteur.cancelReading()
        return res
    }
}

// MARK: - Son

protocol SourceSon: AnyObject {
    func demarrer() throws
    func suivant() -> CMSampleBuffer?
}

final class SonMusique: SourceSon {
    private let lecteur: AVAssetReader
    private let sortie: AVAssetReaderAudioMixOutput

    init(compo: AVComposition, piste: AVAssetTrack, mix: AVAudioMix, duree: CMTime) throws {
        lecteur = try AVAssetReader(asset: compo)
        sortie = AVAssetReaderAudioMixOutput(audioTracks: [piste], audioSettings: Montage360.formatPCM)
        sortie.audioMix = mix
        guard lecteur.canAdd(sortie) else { throw ErreurMontage.message("Lecture de la musique impossible.") }
        lecteur.add(sortie)
        lecteur.timeRange = CMTimeRange(start: .zero, duration: duree)
    }

    func demarrer() throws {
        guard lecteur.startReading() else {
            throw ErreurMontage.message("Lecture de la musique impossible : \(lecteur.error?.localizedDescription ?? "")")
        }
    }

    func suivant() -> CMSampleBuffer? {
        sortie.copyNextSampleBuffer()
    }
}

/// Silence stéréo 44,1 kHz, par paquets de 0,1 s.
final class SonMuet: SourceSon {
    private let total: Int
    private var position = 0
    private let format: CMAudioFormatDescription

    init(duree: Double) throws {
        total = max(0, Int(duree * 44100))
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 44100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: AudioFormatFlags(kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked),
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0)
        var description: CMAudioFormatDescription?
        let statut = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                                    magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                                    formatDescriptionOut: &description)
        guard statut == noErr, let description else { throw ErreurMontage.message("Piste muette impossible.") }
        format = description
    }

    func demarrer() throws {}

    func suivant() -> CMSampleBuffer? {
        guard position < total else { return nil }
        let n = min(4410, total - position)
        let octets = n * 4
        var bloc: CMBlockBuffer?
        let statutBloc = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: octets,
                                                            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                            offsetToData: 0, dataLength: octets,
                                                            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &bloc)
        guard statutBloc == kCMBlockBufferNoErr, let bloc else { return nil }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: bloc, offsetIntoDestination: 0, dataLength: octets)
        var tampon: CMSampleBuffer?
        let statut = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: bloc, formatDescription: format, sampleCount: n,
            presentationTimeStamp: CMTime(value: CMTimeValue(position), timescale: 44100),
            packetDescriptions: nil, sampleBufferOut: &tampon)
        guard statut == noErr else { return nil }
        position += n
        return tampon
    }
}
