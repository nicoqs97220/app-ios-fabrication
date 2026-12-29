import AVFoundation
import CoreImage
import UIKit

/// Version démo (demande de NicosS, 28/12/2026) : la photo sort en petite taille, couverte du logo 360 FWI.
/// Le détail n'existe pas dans le fichier : aucun outil ne peut retrouver la vraie photo. Rien n'est gardé ni mis dans la galerie.
enum FiligraneDemo {
    static let texte = "DÉMO · 360 FWI"

    /// Logos en travers de l'image, à une place et un angle différents à chaque photo.
    static func dessiner(_ t: CGSize, _ c: CGContext) {
        UIGraphicsPushContext(c); defer { UIGraphicsPopContext() }
        let logo = UIImage(named: "Logo360FWI"), pas = min(t.width, t.height) * 0.42
        let angle = CGFloat.random(in: -0.62 ... -0.38), dx = CGFloat.random(in: 0..<pas), dy = CGFloat.random(in: 0..<pas)
        let police = UIFont.systemFont(ofSize: pas * 0.105, weight: .heavy)
        let ombre = NSShadow(); ombre.shadowColor = UIColor.black.withAlphaComponent(0.6); ombre.shadowBlurRadius = 3
        let attributs: [NSAttributedString.Key: Any] = [.font: police, .foregroundColor: UIColor.white.withAlphaComponent(0.8), .shadow: ombre]
        c.saveGState()
        c.translateBy(x: t.width / 2, y: t.height / 2); c.rotate(by: angle)
        let d = hypot(t.width, t.height) / 2 + pas
        var y = -d + dy, ligne = 0
        while y < d {
            var x = -d + dx + (ligne % 2 == 0 ? 0 : pas / 2)
            while x < d {
                if let logo { logo.draw(in: CGRect(x: x, y: y, width: pas * 0.72, height: pas * 0.72 * logo.size.height / logo.size.width), blendMode: .normal, alpha: 0.6) }
                (texte as NSString).draw(at: CGPoint(x: x - pas * 0.1, y: y + pas * 0.6), withAttributes: attributs)
                x += pas
            }
            y += pas * 0.86; ligne += 1
        }
        c.restoreGState()
        // Bandeau plein au milieu : il passe sur les visages.
        let h = t.height * 0.075, r = CGRect(x: 0, y: t.height * CGFloat.random(in: 0.36...0.5), width: t.width, height: h)
        UIColor.black.withAlphaComponent(0.55).setFill(); c.fill(r)
        let gros: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: min(h * 0.6, t.width * 0.09), weight: .black), .foregroundColor: UIColor.white]
        let m = (texte as NSString).size(withAttributes: gros)
        (texte as NSString).draw(at: CGPoint(x: (t.width - m.width) / 2, y: r.midY - m.height / 2), withAttributes: gros)
    }

    private static func toile(_ t: CGSize, opaque: Bool, _ f: (CGContext) -> Void) -> UIImage {
        let r = UIGraphicsImageRendererFormat(); r.scale = 1; r.opaque = opaque; r.preferredRange = .standard
        return UIGraphicsImageRenderer(size: t, format: r).image { f($0.cgContext) }
    }

    /// Remplace la photo par sa version démo : 480 points sur le grand côté.
    static func photo(_ u: URL) throws {
        guard let i = UIImage(contentsOfFile: u.path), i.size.width > 0 else { throw ErreurMontage.message("Photo de démo illisible.") }
        let e = min(1, 480 / max(i.size.width, i.size.height)), t = CGSize(width: (i.size.width * e).rounded(), height: (i.size.height * e).rounded())
        let n = toile(t, opaque: true) { c in i.draw(in: CGRect(origin: .zero, size: t)); dessiner(t, c) }
        guard let d = n.jpegData(compressionQuality: 0.6) else { throw ErreurMontage.message("Photo de démo impossible.") }
        try d.write(to: u, options: .atomic)
    }

    /// Même chose pour un boomerang : 360 × 640, logos sur chaque image.
    static func video(_ u: URL) async throws {
        let a = AVURLAsset(url: u)
        guard let piste = try await a.loadTracks(withMediaType: .video).first else { throw ErreurMontage.message("Vidéo de démo vide.") }
        let n = try await piste.load(.naturalSize), t = CGSize(width: 360, height: 640)
        guard let marque = toile(t, opaque: false, { dessiner(t, $0) }).cgImage else { throw ErreurMontage.message("Démo impossible.") }
        let dessus = CIImage(cgImage: marque)
        let compo = AVMutableVideoComposition(asset: a) { q in
            let s = q.sourceImage.transformed(by: CGAffineTransform(scaleX: t.width / n.width, y: t.height / n.height))
            q.finish(with: dessus.composited(over: s).cropped(to: CGRect(origin: .zero, size: t)), context: nil)
        }
        compo.renderSize = t
        let sortie = u.deletingLastPathComponent().appendingPathComponent("f-" + u.lastPathComponent)
        try? FileManager.default.removeItem(at: sortie)
        guard let x = AVAssetExportSession(asset: a, presetName: AVAssetExportPresetMediumQuality) else { throw ErreurMontage.message("Démo impossible.") }
        x.videoComposition = compo; x.outputURL = sortie; x.outputFileType = .mp4
        await x.export()
        guard x.status == .completed else { throw x.error ?? ErreurMontage.message("Démo impossible.") }
        try FileManager.default.removeItem(at: u)
        try FileManager.default.moveItem(at: sortie, to: u)
    }

    /// Image fixe envoyée pour le QR code de démo.
    static func image(_ u: URL) async -> Data? {
        if TypeSeance.estImage(u) {
            guard let i = UIImage(contentsOfFile: u.path) else { return nil }
            return i.jpegData(compressionQuality: 0.6)
        }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true
        guard let c = try? await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: c).jpegData(compressionQuality: 0.6)
    }
}
