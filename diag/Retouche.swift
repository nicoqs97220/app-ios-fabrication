import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Retouches des photos (demande de NicosS, 28/12/2026) : fond retiré derrière les invités et peau lissée.
/// Tout se fait sur l'appareil : aucune photo ne part ailleurs, aucun abonnement.
struct RetouchePhoto: Equatable {
    static let nomImage = "fond-derriere.jpg"

    enum Fond: String, CaseIterable, Identifiable {
        case aucun, flou, couleur, image
        var id: String { rawValue }
        var titre: String {
            switch self {
            case .aucun: return "Vrai décor"
            case .flou: return "Flou"
            case .couleur: return "Couleur"
            case .image: return "Image"
            }
        }
    }

    static let niveaux = ["Sans", "Léger", "Moyen", "Fort"]

    var fond: Fond = .aucun
    var couleur = "#F4E3D7"
    /// Image à mettre derrière les invités : fichier de l'événement, ou octets pendant le réglage.
    var image: URL?
    var donnees: Data?
    /// 0 : sans, 1 : léger, 2 : moyen, 3 : fort.
    var beaute = 0

    var active: Bool { fond != .aucun || beaute > 0 }

    /// Image de fond redressée (gardée en mémoire : elle sert à chaque photo et au direct).
    var imageDeFond: CIImage? {
        if let donnees { return Self.lire(donnees, cle: "octets-\(donnees.count)-\(donnees.hashValue)") }
        guard let image, let d = try? FileManager.default.attributesOfItem(atPath: image.path)[.modificationDate] as? Date else { return nil }
        let cle = "\(image.path)-\(d.timeIntervalSince1970)"
        if let i = Self.lues.object(forKey: cle as NSString) { return i }
        return (try? Data(contentsOf: image)).flatMap { Self.lire($0, cle: cle) }
    }

    private static let lues: NSCache<NSString, CIImage> = { let c = NSCache<NSString, CIImage>(); c.countLimit = 3; return c }()
    private static func lire(_ d: Data, cle: String) -> CIImage? {
        if let i = lues.object(forKey: cle as NSString) { return i }
        guard let c = MontagePhoto.lire(d, pour: CGSize(width: 1600, height: 1600)) else { return nil }
        let i = CIImage(cgImage: c)
        lues.setObject(i, forKey: cle as NSString)
        return i
    }
}

/// Calculs des retouches. Une instance par usage (direct ou photo) : le détourage suit les images qui se succèdent.
final class Retouche {
    /// Calculs faits dans les couleurs de l'écran, comme les essais de réglage.
    static let contexte = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    enum Echec: LocalizedError {
        case detourage, personne, imageAbsente
        var errorDescription: String? {
            switch self {
            case .detourage: return "Le fond n'a pas pu être retiré sur cette photo : elle garde son vrai décor."
            case .personne: return "Personne n'a été reconnu sur cette photo : elle garde son vrai décor."
            case .imageAbsente: return "L'image de fond manque : la photo garde son vrai décor."
            }
        }
    }

    private let decoupe = VNGeneratePersonSegmentationRequest()
    private let visages = VNDetectFaceRectanglesRequest()
    private var boites: [CGRect] = []
    private var boitesLe = Date.distantPast
    private let direct: Bool

    init(direct: Bool = false) {
        self.direct = direct
        decoupe.qualityLevel = direct ? .fast : .accurate
        decoupe.outputPixelFormat = kCVPixelFormatType_OneComponent8
        #if targetEnvironment(simulator)
        decoupe.usesCPUOnly = true
        visages.usesCPUOnly = true
        #endif
    }

    /// Photo retouchée. En cas d'échec, la photo d'origine est rendue avec l'explication : jamais de photo perdue.
    static func photo(_ c: CGImage, _ r: RetouchePhoto) -> (CGImage, String?) {
        guard r.active else { return (c, nil) }
        let i = CIImage(cgImage: c), (n, e) = Retouche().appliquer(i, r)
        return (contexte.createCGImage(n, from: i.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) ?? c, e?.localizedDescription)
    }

    func appliquer(_ i: CIImage, _ r: RetouchePhoto) -> (CIImage, Error?) {
        var n = i, echec: Error?
        if r.beaute > 0 { n = lisser(n, force: [0, 0.35, 0.6, 0.85][min(3, r.beaute)]) }
        if r.fond != .aucun {
            do { n = try changerFond(n, origine: i, r) } catch { echec = error }
        }
        return (n, echec)
    }

    // MARK: - Fond

    private func changerFond(_ i: CIImage, origine: CIImage, _ r: RetouchePhoto) throws -> CIImage {
        let e = i.extent
        let derriere: CIImage
        switch r.fond {
        case .aucun: return i
        case .flou:
            derriere = i.clampedToExtent().applyingGaussianBlur(sigma: Double(max(e.width, e.height)) * 0.018).cropped(to: e)
        case .couleur:
            derriere = CIImage(color: CIColor(color: UIColor(hexa: r.couleur))).cropped(to: e)
        case .image:
            guard let f = r.imageDeFond else { throw Echec.imageAbsente }
            let k = max(e.width / f.extent.width, e.height / f.extent.height)
            let g = f.transformed(by: CGAffineTransform(scaleX: k, y: k))
            derriere = g.transformed(by: CGAffineTransform(translationX: e.midX - g.extent.midX, y: e.midY - g.extent.midY)).cropped(to: e)
        }
        do { try VNImageRequestHandler(ciImage: origine, options: [:]).perform([decoupe]) } catch { throw Echec.detourage }
        guard let b = decoupe.results?.first?.pixelBuffer else { throw Echec.detourage }
        if !direct { Self.garderLesInvites(b) }
        var m = CIImage(cvPixelBuffer: b)
        m = m.transformed(by: CGAffineTransform(scaleX: e.width / m.extent.width, y: e.height / m.extent.height))
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
        if !direct {
            if Self.moyenne(m) < 0.01 { throw Echec.personne }
            // Sécurité : si un visage reconnu disparaît avec le décor, le détourage est faux. On garde la photo entière.
            try? VNImageRequestHandler(ciImage: origine, options: [:]).perform([visages])
            let zones = (visages.results ?? []).map(\.boundingBox), haut = zones.map(\.height).max() ?? 0
            for z in zones where z.height >= haut * 0.6 {
                let c = CGRect(x: e.minX + z.minX * e.width, y: e.minY + z.minY * e.height, width: z.width * e.width, height: z.height * e.height)
                if Self.moyenne(m, dans: c.insetBy(dx: c.width * 0.2, dy: c.height * 0.2)) < 0.6 { throw Echec.detourage }
            }
        }
        let f = CIFilter.blendWithRedMask()
        f.inputImage = i
        f.backgroundImage = derriere
        f.maskImage = m
        guard let o = f.outputImage else { throw Echec.detourage }
        return o.cropped(to: e)
    }

    /// Efface les bouts de décor pris pour des invités (passant à moitié reconnu au fond) : même règle que sur Android.
    /// On garde les ensembles nets d'au moins 15 % du plus grand, avec leur bord doux (cheveux, doigts).
    static func garderLesInvites(_ b: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent8, CVPixelBufferLockBaseAddress(b, []) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return }
        let p = base.assumingMemoryBound(to: UInt8.self), ligne = CVPixelBufferGetBytesPerRow(b)
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), n = w * h
        guard n > 0 else { return }
        var groupe = [Int32](repeating: 0, count: n), file = [Int32](repeating: 0, count: n), dist = [Int32](repeating: -1, count: n)
        var tailles = [0]
        groupe.withUnsafeMutableBufferPointer { groupe in file.withUnsafeMutableBufferPointer { file in dist.withUnsafeMutableBufferPointer { dist in
            for y in 0..<h { for x in 0..<w where groupe[y * w + x] == 0 && p[y * ligne + x] >= 200 {
                let g = Int32(tailles.count); var a = 0, z = 1
                file[0] = Int32(y * w + x); groupe[y * w + x] = g
                while a < z {
                    let k = Int(file[a]), kx = k % w, ky = k / w; a += 1
                    for d in 0..<4 {
                        let vx = kx + (d == 0 ? -1 : d == 1 ? 1 : 0), vy = ky + (d == 2 ? -1 : d == 3 ? 1 : 0)
                        if vx < 0 || vx >= w || vy < 0 || vy >= h { continue }
                        let q = vy * w + vx
                        if groupe[q] == 0 && p[vy * ligne + vx] >= 200 { groupe[q] = g; file[z] = Int32(q); z += 1 }
                    }
                }
                tailles.append(z)
            } }
            // Aucun ensemble net : on ne touche à rien, les contrôles suivants décident.
            guard tailles.count > 1 else { return }
            let mini = tailles.max()! * 15 / 100, loin = Int32(max(3, max(w, h) / 80))
            var a = 0, z = 0
            for k in 0..<n where groupe[k] != 0 && tailles[Int(groupe[k])] >= mini { dist[k] = 0; file[z] = Int32(k); z += 1 }
            while a < z {
                let k = Int(file[a]), kx = k % w, ky = k / w; a += 1
                if dist[k] >= loin { continue }
                for d in 0..<4 {
                    let vx = kx + (d == 0 ? -1 : d == 1 ? 1 : 0), vy = ky + (d == 2 ? -1 : d == 3 ? 1 : 0)
                    if vx < 0 || vx >= w || vy < 0 || vy >= h { continue }
                    let q = vy * w + vx
                    if dist[q] < 0 && p[vy * ligne + vx] != 0 { dist[q] = dist[k] + 1; file[z] = Int32(q); z += 1 }
                }
            }
            for y in 0..<h { for x in 0..<w where dist[y * w + x] < 0 { p[y * ligne + x] = 0 } }
        } } }
    }

    /// Part de l'image occupée par les personnes (0 à 1).
    static func moyenne(_ m: CIImage, dans zone: CGRect? = nil) -> Double {
        let f = CIFilter.areaAverage()
        f.inputImage = m
        f.extent = zone ?? m.extent
        guard let o = f.outputImage else { return 0 }
        var p = [UInt8](repeating: 0, count: 4)
        contexte.render(o, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return Double(p[0]) / 255
    }

    // MARK: - Peau

    /// Lisse la peau des visages sans l'éclaircir ; les yeux, la bouche, les cheveux et les bijoux restent nets.
    private func lisser(_ i: CIImage, force: Double) -> CIImage {
        let e = i.extent
        if !direct || Date().timeIntervalSince(boitesLe) > 0.3 {
            boitesLe = Date()
            try? VNImageRequestHandler(ciImage: i, options: [:]).perform([visages])
            boites = (visages.results ?? []).map(\.boundingBox)
        }
        let zones = boites.map { CGRect(x: $0.minX * e.width, y: $0.minY * e.height, width: $0.width * e.width, height: $0.height * e.height) }
            .filter { $0.height > 24 }
        guard let haut = zones.map(\.height).max(), let ovales = Self.masque(zones, e.size) else { return i }
        let rayon = max(1.5, Double(haut) * 0.022)
        let lisse = i.clampedToExtent().applyingGaussianBlur(sigma: rayon).cropped(to: e)
        // Là où l'image a du détail (œil, bouche, cheveux), on ne touche à rien.
        let ecart = i.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: lisse]).applyingFilter("CIMaximumComponent")
        let detail = ecart.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 7, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 7, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 7, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputBiasVector": CIVector(x: -0.3, y: -0.3, z: -0.3, w: 0)])
            .applyingFilter("CIColorClamp").clampedToExtent().applyingGaussianBlur(sigma: rayon * 0.35).cropped(to: e)
        let peau = detail.applyingFilter("CIColorInvert")
            .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: ovales.transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))])
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: force * 0.8, y: 0, z: 0, w: 0)])
        let f = CIFilter.blendWithRedMask()
        f.inputImage = lisse
        f.backgroundImage = i
        f.maskImage = peau
        return f.outputImage?.cropped(to: e) ?? i
    }

    /// Un ovale adouci par visage (blanc sur noir), à la taille de l'image.
    private static func masque(_ zones: [CGRect], _ t: CGSize) -> CIImage? {
        let k: CGFloat = 0.25, l = Int((t.width * k).rounded(.up)), h = Int((t.height * k).rounded(.up))
        guard l > 0, h > 0, let c = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.setFillColor(gray: 0, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: l, height: h))
        c.setFillColor(gray: 1, alpha: 1)
        for z in zones {
            c.fillEllipse(in: CGRect(x: (z.minX - z.width * 0.08) * k, y: (z.minY - z.height * 0.1) * k, width: z.width * 1.16 * k, height: z.height * 1.28 * k))
        }
        guard let m = c.makeImage(), let haut = zones.map(\.height).max() else { return nil }
        let i = CIImage(cgImage: m), e = i.extent
        return i.clampedToExtent().applyingGaussianBlur(sigma: Double(haut * k) * 0.05).cropped(to: e)
            .transformed(by: CGAffineTransform(scaleX: t.width / e.width, y: t.height / e.height))
    }
}
