import AVFoundation
import CoreImage
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Image en direct, à part pour ne redessiner que l'aperçu.
final class ImageDirecte: ObservableObject {
    @Published var image: UIImage?
}

/// Appareil photo de l'iPhone (avant ou arrière) pour les séances Photo.
final class CameraPhoto: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let sortie = AVCapturePhotoOutput()
    private let file = DispatchQueue(label: "fwi360.photo")
    private var configuree = false
    private var suite: CheckedContinuation<Data, Error>?
    /// Images de la caméra avec le filtre choisi (vide quand le filtre est « Original »).
    let direct = ImageDirecte()
    private let flux = AVCaptureVideoDataOutput()
    private let fileFlux = DispatchQueue(label: "fwi360.photo.direct")
    private var filtre: FiltrePhoto = .original
    private var retouche = RetouchePhoto()
    private let retoucheur = Retouche(direct: true)
    private var derniereImage = Date.distantPast

    func filtrer(_ f: FiltrePhoto, _ r: RetouchePhoto = RetouchePhoto()) {
        fileFlux.async {
            self.filtre = f
            self.retouche = r
            DispatchQueue.main.async { self.direct.image = nil }
        }
    }

    func preparer(avant: Bool) async throws {
        let autorise = await AVCaptureDevice.requestAccess(for: .video)
        guard autorise else {
            throw ErreurMontage.message("Autorise la caméra : Réglages › \(Marque.app) › Appareil photo.")
        }
        try await withCheckedThrowingContinuation { (s: CheckedContinuation<Void, Error>) in
            file.async {
                do {
                    try self.configurer(avant: avant)
                    s.resume()
                } catch {
                    s.resume(throwing: error)
                }
            }
        }
    }

    private func configurer(avant: Bool) throws {
        if !configuree {
            guard let appareil = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: avant ? .front : .back) else {
                throw ErreurMontage.message(avant ? "Caméra avant introuvable." : "Caméra arrière introuvable.")
            }
            let entree = try AVCaptureDeviceInput(device: appareil)
            session.beginConfiguration()
            session.sessionPreset = .photo
            guard session.canAddInput(entree), session.canAddOutput(sortie) else {
                session.commitConfiguration()
                throw ErreurMontage.message("Caméra indisponible.")
            }
            session.addInput(entree)
            session.addOutput(sortie)
            flux.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            flux.alwaysDiscardsLateVideoFrames = true
            flux.setSampleBufferDelegate(self, queue: fileFlux)
            if session.canAddOutput(flux) { session.addOutput(flux) }
            session.commitConfiguration()
            if let c = flux.connection(with: .video) {
                if c.isVideoOrientationSupported { c.videoOrientation = .portrait }
                if c.isVideoMirroringSupported {
                    c.automaticallyAdjustsVideoMirroring = false
                    c.isVideoMirrored = avant
                }
            }
            if let c = sortie.connection(with: .video), c.isVideoOrientationSupported {
                c.videoOrientation = .portrait
            }
            configuree = true
        }
        if !session.isRunning { session.startRunning() }
    }

    /// Prend une photo (JPEG) et renvoie ses octets.
    func prendre() async throws -> Data {
        try await withCheckedThrowingContinuation { (s: CheckedContinuation<Data, Error>) in
            file.async {
                self.suite = s
                let reglages = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                self.sortie.capturePhoto(with: reglages, delegate: self)
            }
        }
    }

    func arreter() {
        file.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
}

extension CameraPhoto: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let s = suite
        suite = nil
        if let error {
            s?.resume(throwing: error)
        } else if let d = photo.fileDataRepresentation() {
            s?.resume(returning: d)
        } else {
            s?.resume(throwing: ErreurMontage.message("Photo illisible."))
        }
    }
}

extension CameraPhoto: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard filtre != .original || retouche.active, Date().timeIntervalSince(derniereImage) > 0.035,
              let b = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        derniereImage = Date()
        var i = CIImage(cvPixelBuffer: b)
        let e = min(1, 900 / max(i.extent.width, i.extent.height))
        i = i.transformed(by: CGAffineTransform(scaleX: e, y: e))
        let cote = i.extent
        if retouche.active { i = retoucheur.appliquer(i, retouche).0 }
        guard let c = FiltrePhoto.contexte.createCGImage(filtre.appliquer(i), from: cote) else { return }
        DispatchQueue.main.async { self.direct.image = UIImage(cgImage: c) }
    }
}

/// Photo finie au format choisi : décor, photos dans leurs emplacements (recadrées au centre), texte,
/// autocollants, puis cadre PNG par-dessus. Le même dessin sert à l'aperçu et à la photo du client.
enum MontagePhoto {
    /// Renvoie les remarques à montrer (fond non retiré sur une photo, par exemple).
    @discardableResult
    static func composer(photos: [Data], style: StylePhoto, vers sortie: URL) throws -> [String] {
        var illisible: Int?
        var remarques: [String] = []
        let image = feuille(style: style) { i, zone in
            guard i < photos.count else { return nil }
            guard let c = lire(photos[i], pour: zone) else { illisible = i + 1; return nil }
            let (n, remarque) = Retouche.photo(c, style.retouche)
            if let remarque, !remarques.contains(remarque) { remarques.append(remarque) }
            return style.filtre.appliquer(n)
        }
        if let illisible { throw ErreurMontage.message("Photo \(illisible) illisible.") }
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else {
            throw ErreurMontage.message("Enregistrement de la photo impossible.")
        }
        try FileManager.default.createDirectory(at: sortie.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: sortie, options: .atomic)
        return remarques
    }

    /// Lit une photo redressée, juste assez grande pour remplir l'emplacement (un reflex de 24 millions
    /// de points quatre fois de suite remplirait la mémoire de l'iPad).
    static func lire(_ d: Data, pour zone: CGSize) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              var l = p[kCGImagePropertyPixelWidth] as? CGFloat, var h = p[kCGImagePropertyPixelHeight] as? CGFloat,
              l > 0, h > 0 else { return nil }
        if ((p[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5 { swap(&l, &h) }
        let echelle = min(1, max(zone.width / l, zone.height / h))
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: Int((max(l, h) * echelle).rounded(.up))]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary)
    }

    /// Grande photo choisie pour le fond : redressée et ramenée à une taille raisonnable, en JPEG.
    static func reduire(_ d: Data, cote: CGFloat = 2000) -> Data? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil),
              let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                                                 kCGImageSourceThumbnailMaxPixelSize: Int(cote)] as [CFString: Any] as CFDictionary) else { return nil }
        return UIImage(cgImage: c).jpegData(compressionQuality: 0.86)
    }

    /// Le cadre PNG a-t-il la forme du format ? Sinon il n'est pas posé (il serait déformé).
    static func cadreVaAvec(_ t: CGSize, _ f: FormatPhoto) -> Bool {
        t.height > 0 && abs(t.width / t.height - CGFloat(f.largeur) / CGFloat(f.hauteur)) <= 0.01
    }

    /// Dessine la feuille. `echelle` < 1 pour un aperçu. `photo` donne l'image de l'emplacement (numéro, taille en pixels).
    static func feuille(style: StylePhoto, donneesCadre: Data? = nil, donneesFond: Data? = nil, echelle: CGFloat = 1,
                        sansAutocollants: Bool = false, photo: (Int, CGSize) -> CGImage?) -> UIImage {
        let f = style.format, d = style.decor
        let L = CGFloat(f.largeur), H = CGFloat(f.hauteur)
        let r = UIGraphicsImageRendererFormat()
        r.scale = 1
        r.opaque = true
        r.preferredRange = .standard
        let zones = f.emplacements(d)
        return UIGraphicsImageRenderer(size: CGSize(width: (L * echelle).rounded(), height: (H * echelle).rounded()), format: r).image { rc in
            let c = rc.cgContext
            c.interpolationQuality = .high
            c.scaleBy(x: echelle, y: echelle)
            fond(d, CGRect(x: 0, y: 0, width: L, height: H), c)
            if d.fond == .image, let img = donneesFond.flatMap({ UIImage(data: $0) }) ?? style.fond.flatMap({ UIImage(contentsOfFile: $0.path) }),
               img.size.width > 0, img.size.height > 0 {
                let e = max(L / img.size.width, H / img.size.height) * CGFloat(max(1, d.imageZoom))
                let w = img.size.width * e, h = img.size.height * e
                img.draw(in: CGRect(x: (L - w) * CGFloat(d.imageX), y: (H - h) * CGFloat(d.imageY), width: w, height: h))
                if d.imageVoile > 0 {
                    UIColor.white.withAlphaComponent(CGFloat(min(0.9, d.imageVoile))).setFill()
                    c.fill(CGRect(x: 0, y: 0, width: L, height: H))
                }
            }
            for (i, z) in zones.enumerated() {
                autoreleasepool {
                    guard let p = photo(i, CGSize(width: z.width * echelle, height: z.height * echelle)) else { return }
                    c.saveGState()
                    if zones.count > 1 || d.marge {
                        switch d.forme {
                        case .rectangle: c.clip(to: z)
                        case .arrondi: UIBezierPath(roundedRect: z, cornerRadius: min(z.width, z.height) * 0.09).addClip()
                        case .ovale: UIBezierPath(ovalIn: z).addClip()
                        }
                    } else {
                        c.clip(to: z)
                    }
                    let w = CGFloat(p.width), h = CGFloat(p.height)
                    let e = max(z.width / w, z.height / h)
                    UIImage(cgImage: p).draw(in: CGRect(x: z.midX - w * e / 2, y: z.midY - h * e / 2, width: w * e, height: h * e))
                    c.restoreGState()
                }
            }
            texte(d, f, L, H, surPhoto: zones.count == 1 && !d.marge)
            if !sansAutocollants { for a in d.autocollants { autocollant(a, L, H, c) } }
            let img = donneesCadre.flatMap { UIImage(data: $0) } ?? style.cadre.flatMap { UIImage(contentsOfFile: $0.path) }
            if let img, cadreVaAvec(img.size, f) { img.draw(in: CGRect(x: 0, y: 0, width: L, height: H)) }
        }
    }

    private static func fond(_ d: DecorPhoto, _ r: CGRect, _ c: CGContext) {
        let c1 = UIColor(hexa: d.couleur1), c2 = UIColor(hexa: d.couleur2)
        c1.setFill()
        c.fill(r)
        switch d.fond {
        case .uni, .image:
            break
        case .rayures:
            c.setStrokeColor(c2.cgColor)
            c.setLineWidth(22)
            var x = -r.height
            while x < r.width + 60 {
                c.move(to: CGPoint(x: x, y: r.height + 30))
                c.addLine(to: CGPoint(x: x + r.height + 60, y: -30))
                x += 62
            }
            c.strokePath()
        case .pois:
            c2.setFill()
            var ligne = 0
            var y: CGFloat = 0
            while y < r.height + 40 {
                var x: CGFloat = ligne % 2 == 0 ? 0 : 40
                while x < r.width + 40 {
                    c.fillEllipse(in: CGRect(x: x - 11, y: y - 11, width: 22, height: 22))
                    x += 80
                }
                y += 40
                ligne += 1
            }
        case .vichy:
            c2.withAlphaComponent(0.45).setFill()
            var x: CGFloat = 0
            while x < r.width { c.fill(CGRect(x: x, y: 0, width: 40, height: r.height)); x += 80 }
            var y: CGFloat = 0
            while y < r.height { c.fill(CGRect(x: 0, y: y, width: r.width, height: 40)); y += 80 }
        case .confettis:
            // Tirage fixe : le même dessin à chaque photo et sur la page PC.
            var g: UInt32 = 360
            func hasard() -> CGFloat { g = (g &* 1_103_515_245 &+ 12_345) & 0x7fff_ffff; return CGFloat(g >> 8) / CGFloat(0x7f_ffff) }
            let palette = [c2, UIColor(hexa: "#F2B705"), UIColor(hexa: "#2A9D8F"), UIColor(hexa: "#3A86FF")]
            for i in 0..<Int(r.width * r.height / 5200) {
                let x = hasard() * r.width, y = hasard() * r.height, a = hasard() * .pi
                c.saveGState()
                c.translateBy(x: x, y: y)
                c.rotate(by: a)
                palette[i % 4].setFill()
                c.fill(CGRect(x: -11, y: -5, width: 22, height: 10))
                c.restoreGState()
            }
        case .degrade:
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [c1.cgColor, c2.cgColor] as CFArray, locations: [0, 1]) {
                c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: r.height), options: [])
            }
        }
    }

    private static func texte(_ d: DecorPhoto, _ f: FormatPhoto, _ L: CGFloat, _ H: CGFloat, surPhoto: Bool) {
        let t = d.texte.trimmingCharacters(in: .whitespacesAndNewlines), s = d.sousTexte.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty || !s.isEmpty else { return }
        let bande = f.bandeTexte(surPhoto: surPhoto)
        var attributs: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor(hexa: d.couleurTexte)]
        if surPhoto {
            let o = NSShadow()
            o.shadowColor = UIColor.black.withAlphaComponent(0.6)
            o.shadowBlurRadius = 10
            attributs[.shadow] = o
        }
        /// La plus grande taille qui tient dans la largeur et la hauteur données.
        func ligne(_ x: String, max m: CGFloat) -> (NSAttributedString, CGSize) {
            var taille = m
            while true {
                attributs[.font] = d.police.police(taille)
                let a = NSAttributedString(string: x, attributes: attributs)
                let b = a.size()
                if b.width <= bande.width || taille <= 16 { return (a, b) }
                taille *= 0.94
            }
        }
        let h1 = min(bande.height * (s.isEmpty ? 0.5 : 0.4), L * 0.16)
        var lignes: [(NSAttributedString, CGSize)] = []
        if !t.isEmpty { lignes.append(ligne(t, max: h1)) }
        if !s.isEmpty { lignes.append(ligne(s, max: h1 * 0.5)) }
        let tot = lignes.reduce(0) { $0 + $1.1.height }, larg = lignes.map(\.1.width).max() ?? 0
        let cx = min(max(larg / 2, L - larg / 2), max(larg / 2, L / 2 + CGFloat(d.texteX) * L))
        var y = min(max(0, H - tot), max(0, bande.midY + CGFloat(d.texteY) * H - tot / 2))
        for (a, b) in lignes {
            a.draw(at: CGPoint(x: cx - b.width / 2, y: y))
            y += b.height
        }
    }

    private static func autocollant(_ a: DecorPhoto.Autocollant, _ L: CGFloat, _ H: CGFloat, _ c: CGContext) {
        c.saveGState()
        c.translateBy(x: L * a.x, y: H * a.y)
        c.rotate(by: a.angle * .pi / 180)
        if let i = a.uiImage {
            let l = L * CGFloat(a.taille), h = l * i.size.height / i.size.width
            i.draw(in: CGRect(x: -l / 2, y: -h / 2, width: l, height: h))
        } else {
            let t = NSAttributedString(string: a.emoji, attributes: [.font: UIFont.systemFont(ofSize: L * a.taille)])
            let b = t.size()
            t.draw(at: CGPoint(x: -b.width / 2, y: -b.height / 2))
        }
        c.restoreGState()
    }

    /// Image ou logo à poser sur le cadre : 1000 points au plus, PNG si elle a du transparent, sinon JPEG.
    static func imagePosee(_ d: Data) -> (base64: String, taille: CGSize)? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil),
              let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                                                 kCGImageSourceThumbnailMaxPixelSize: 1000] as [CFString: Any] as CFDictionary) else { return nil }
        let opaque = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(c.alphaInfo)
        let i = UIImage(cgImage: c)
        guard let o = opaque ? i.jpegData(compressionQuality: 0.86) : i.pngData() else { return nil }
        return (o.base64EncodedString(), CGSize(width: c.width, height: c.height))
    }

    /// Invités dessinés, pour l'aperçu sans vraie photo.
    static func exemple(_ i: Int, _ t: CGSize, retouche: RetouchePhoto = RetouchePhoto()) -> CGImage? {
        guard t.width >= 1, t.height >= 1 else { return nil }
        let r = UIGraphicsImageRendererFormat()
        r.scale = 1
        r.opaque = true
        let murs = ["#CFE3EA", "#F1DDC9", "#DCD3EA", "#D5E6D0"], habits = ["#C8553D", "#2F6F7E", "#E0A030", "#7A4E8A"]
        let peaux = ["#5B3A29", "#8A5A3C", "#6E4530", "#A5714E"]
        return UIGraphicsImageRenderer(size: t, format: r).image { rc in
            let c = rc.cgContext
            UIColor(hexa: retouche.fond == .couleur ? retouche.couleur : murs[i % 4]).setFill()
            c.fill(CGRect(origin: .zero, size: t))
            if retouche.fond == .image, let f = retouche.imageDeFond, let g = Retouche.contexte.createCGImage(f, from: f.extent) {
                let k = max(t.width / f.extent.width, t.height / f.extent.height), w = f.extent.width * k, h = f.extent.height * k
                UIImage(cgImage: g).draw(in: CGRect(x: (t.width - w) / 2, y: (t.height - h) / 2, width: w, height: h))
            }
            let u = min(t.width, t.height)
            let places: [CGFloat] = i % 2 == 0 ? [-0.2, 0.2] : [0]
            for (k, dx) in places.enumerated() {
                let x = t.width / 2 + dx * u, y = t.height / 2 - u * 0.06 + CGFloat(k) * u * 0.05
                UIColor(hexa: habits[(i + k) % 4]).setFill()
                UIBezierPath(roundedRect: CGRect(x: x - u * 0.24, y: y + u * 0.17, width: u * 0.48, height: t.height), cornerRadius: u * 0.16).fill()
                UIColor(hexa: "#1E1512").setFill()
                c.fillEllipse(in: CGRect(x: x - u * 0.17, y: y - u * 0.2, width: u * 0.34, height: u * 0.34))
                UIColor(hexa: peaux[(i + k) % 4]).setFill()
                c.fillEllipse(in: CGRect(x: x - u * 0.125, y: y - u * 0.13, width: u * 0.25, height: u * 0.31))
                c.setStrokeColor(UIColor.white.cgColor)
                c.setLineWidth(max(1, u * 0.016))
                c.addArc(center: CGPoint(x: x, y: y + u * 0.05), radius: u * 0.055, startAngle: 0.3, endAngle: .pi - 0.3, clockwise: false)
                c.strokePath()
            }
        }.cgImage
    }

    /// Taille d'une image PNG/JPEG sans la décoder (pour prévenir si le cadre n'a pas la taille du format).
    static func taille(_ d: Data) -> CGSize? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }

    /// Message si le cadre n'a pas la taille du format (nil si tout va bien).
    static func alerteCadre(_ d: Data?, format: FormatPhoto) -> String? {
        guard let d, let t = taille(d) else { return nil }
        if Int(t.width) == format.largeur && Int(t.height) == format.hauteur { return nil }
        let attendu = "\(format.largeur) × \(format.hauteur)"
        if !cadreVaAvec(t, format) {
            return "Ce cadre fait \(Int(t.width)) × \(Int(t.height)) : pas la forme du format \(format.titre) (\(attendu)). Il ne sera pas posé sur les photos."
        }
        return "Ce cadre fait \(Int(t.width)) × \(Int(t.height)) : il sera agrandi à \(attendu)."
    }
}

/// GIF animé tiré d'une vidéo (boomerang court), qui tourne en boucle.
enum GifDepuisVideo {
    static func creer(video: URL, vers sortie: URL, imagesParSeconde: Double = 12, largeur: CGFloat = 480) async throws {
        let asset = AVURLAsset(url: video)
        let duree = try await asset.load(.duration).seconds
        guard duree > 0 else { throw ErreurMontage.message("Vidéo vide : GIF impossible.") }
        let generateur = AVAssetImageGenerator(asset: asset)
        generateur.appliesPreferredTrackTransform = true
        generateur.maximumSize = CGSize(width: largeur, height: largeur * 16 / 9)
        generateur.requestedTimeToleranceBefore = .zero
        generateur.requestedTimeToleranceAfter = .zero
        let n = max(1, Int(duree * imagesParSeconde))
        try? FileManager.default.removeItem(at: sortie)
        guard let dest = CGImageDestinationCreateWithURL(sortie as CFURL, UTType.gif.identifier as CFString, n, nil) else {
            throw ErreurMontage.message("GIF impossible.")
        }
        let global: [String: Any] = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]]
        CGImageDestinationSetProperties(dest, global as CFDictionary)
        let parImage: [String: Any] = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFDelayTime as String: 1.0 / imagesParSeconde]]
        for i in 0..<n {
            let instant = CMTime(seconds: min(duree - 0.001, Double(i) / imagesParSeconde), preferredTimescale: 600)
            let (image, _) = try await generateur.image(at: instant)
            CGImageDestinationAddImage(dest, image, parImage as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw ErreurMontage.message("Écriture du GIF impossible.") }
    }
}

/// Photo ou GIF animé (UIImageView : SwiftUI n'anime pas les GIF).
struct VueImage: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> UIImageView {
        let v = UIImageView()
        v.contentMode = .scaleAspectFit
        v.clipsToBounds = true
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        v.image = Self.charger(url)
        return v
    }

    func updateUIView(_ v: UIImageView, context: Context) {}

    static func charger(_ url: URL) -> UIImage? {
        guard url.pathExtension.lowercased() == "gif",
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return UIImage(contentsOfFile: url.path)
        }
        let n = CGImageSourceGetCount(source)
        var images: [UIImage] = []
        var duree = 0.0
        for i in 0..<n {
            guard let cg = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
            images.append(UIImage(cgImage: cg))
            let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [String: Any]
            let gif = props?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            duree += (gif?[kCGImagePropertyGIFDelayTime as String] as? Double) ?? 0.1
        }
        if images.count > 1 { return UIImage.animatedImage(with: images, duration: duree) }
        return images.first
    }
}

extension UIColor {
    /// « #RRVVBB » (blanc si illisible).
    convenience init(hexa: String) {
        let v = UInt32(hexa.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0xFFFFFF
        self.init(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    var hexa: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func o(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", o(r), o(g), o(b))
    }
}
