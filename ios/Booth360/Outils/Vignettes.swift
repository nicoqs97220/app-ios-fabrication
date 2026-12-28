import UIKit
import ImageIO

/// Petites images (vignettes, aperçu du cadre) lues en taille réduite, gardées en mémoire.
/// Évite de décoder une photo ou un cadre en pleine taille à chaque rafraîchissement de l'écran.
enum Vignettes {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ url: URL, cote: CGFloat) -> UIImage? {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let cle = "\(url.path)|\(Int(cote))|\(date)" as NSString
        if let c = cache.object(forKey: cle) { return c }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: Int(cote * UIScreen.main.scale)]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: cle)
        return image
    }
}
