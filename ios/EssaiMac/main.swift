// Vrai détourage essayé sur Mac, avec le code de l'application (Retouche.swift) : le simulateur ne sait pas le faire.
import AppKit
typealias UIColor = NSColor
extension NSColor { convenience init(hexa: String) {
    let v = UInt32(hexa.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0xFFFFFF
    self.init(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) } }
extension CIColor { convenience init(color c: NSColor) { self.init(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent) } }
enum MontagePhoto { static func lire(_ d: Data, pour zone: CGSize) -> CGImage? {
    guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: Int(max(zone.width, zone.height))] as CFDictionary) } }
func ecrire(_ i: CGImage, _ n: String) { try! NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: n)) }
var echecs = 0
func note(_ ok: Bool, _ t: String) { print(ok ? "OK    " : "ECHEC ", t); if !ok { echecs += 1 } }
for (k, a) in CommandLine.arguments.dropFirst().enumerated() {
    let c = MontagePhoto.lire(try! Data(contentsOf: URL(fileURLWithPath: a)), pour: CGSize(width: 1600, height: 1600))!
    for (nom, f, b) in [("couleur", RetouchePhoto.Fond.couleur, 0), ("flou", .flou, 0), ("tout", .couleur, 3)] {
        var r = RetouchePhoto(); r.fond = f; r.beaute = b; r.couleur = "#0F6E5C"
        let d = Date(), (i, e) = Retouche.photo(c, r); note(e == nil && i.width == c.width, "photo \(k + 1), \(nom) : \(e ?? "faite") en \(String(format: "%.1f", Date().timeIntervalSince(d))) s"); ecrire(i, "mac-\(k + 1)-\(nom).jpg")
    }
}
let g = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
g.setFillColor(gray: 0.5, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
var r = RetouchePhoto(); r.fond = .couleur
note(Retouche.photo(g.makeImage()!, r).1 != nil, "sans personne : expliquée, photo gardée")
exit(echecs == 0 ? 0 : 1)
