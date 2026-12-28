import SwiftUI

/// Forfait de photos vendu avec l'événement (demande de NicosS, 28/12/2026) : « il reste 50 photos sur 200 »,
/// visible à tout moment par l'administrateur et par les hôtesses.
/// Une photo du forfait = une feuille : chaque photo faite compte 1, chaque tirage en plus compte 1.
/// Les photos des autres téléphones de l'événement sont comptées aussi, par la galerie en ligne.
/// Une photo supprimée sur ce téléphone n'est plus comptée.
@MainActor
final class CompteurPhotos: ObservableObject {
    static let partage = CompteurPhotos()
    @Published private(set) var version = 0
    private var dernierAppel: [String: Date] = [:]

    private nonisolated static func fichierEnLigne(_ dossier: URL) -> URL { dossier.appendingPathComponent("photos-en-ligne.json") }
    private nonisolated static func fichierTirages(_ dossier: URL) -> URL { dossier.appendingPathComponent("tirages.json") }

    private nonisolated static func lire<T: Decodable>(_ u: URL, _ defaut: T) -> T {
        (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? defaut
    }

    private nonisolated static func photos(_ dossier: URL, _ sous: String) -> Set<String> {
        let l = (try? FileManager.default.contentsOfDirectory(at: dossier.appendingPathComponent(sous, isDirectory: true), includingPropertiesForKeys: nil)) ?? []
        return Set(l.filter { TypeSeance.estSortie($0) && TypeSeance.de($0) == .photo }.map(Galerie.nomEnLigne))
    }

    /// Nombre de tirages par photo (nom en ligne).
    nonisolated static func tirages(_ dossier: URL) -> [String: Int] { lire(fichierTirages(dossier), [:]) }

    nonisolated static func utilisees(_ dossier: URL) -> Int {
        let enLigne: Set<String> = lire(fichierEnLigne(dossier), [])
        let toutes = photos(dossier, "sorties").union(enLigne).subtracting(photos(dossier, "retirees"))
        return toutes.count + tirages(dossier).values.reduce(0) { $0 + max(0, $1 - 1) }
    }

    func noterTirage(_ photo: URL) {
        let dossier = Galerie.dossierEvenement(photo)
        var t = Self.tirages(dossier)
        t[Galerie.nomEnLigne(photo), default: 0] += 1
        try? JSONEncoder().encode(t).write(to: Self.fichierTirages(dossier), options: .atomic)
        version += 1
    }

    /// Relit la galerie en ligne pour compter les photos des autres téléphones (au plus toutes les 15 secondes).
    func actualiser(_ dossier: URL) async {
        version += 1
        guard Galerie.configuree, Date().timeIntervalSince(dernierAppel[dossier.path] ?? .distantPast) > 15 else { return }
        dernierAppel[dossier.path] = Date()
        guard let noms = try? await Galerie.fichiersEnLigne(evenement: dossier) else { return }
        try? JSONEncoder().encode(noms.filter { $0.hasSuffix("-photo.jpg") }).write(to: Self.fichierEnLigne(dossier), options: .atomic)
        version += 1
    }
}

/// « Il reste 50 photos sur 200 », avec la barre. Rien si l'événement n'a pas de forfait.
struct CompteurVue: View {
    let dossier: URL
    let forfait: Int?
    var petit = false
    @ObservedObject var compteur = CompteurPhotos.partage

    var body: some View {
        if let forfait, forfait > 0 {
            let faites = CompteurPhotos.utilisees(dossier), reste = forfait - faites
            let couleur: Color = reste <= 0 ? .red : reste <= max(5, forfait / 10) ? .orange : .green
            Group {
                if petit {
                    Text(texte(reste, forfait)).font(.caption.bold()).foregroundColor(couleur)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(texte(reste, forfait)).font(.title3.bold()).foregroundColor(couleur)
                        ProgressView(value: Double(min(faites, forfait)), total: Double(forfait)).tint(couleur)
                        Text("\(faites) photo\(faites > 1 ? "s" : "") utilisée\(faites > 1 ? "s" : "")").font(.footnote).foregroundColor(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("compteur")
            .task {
                while !Task.isCancelled {
                    await compteur.actualiser(dossier)
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                }
            }
        }
    }

    private func texte(_ reste: Int, _ forfait: Int) -> String {
        if reste < 0 { return "Forfait de \(forfait) dépassé : \(-reste) photo\(reste < -1 ? "s" : "") en plus" }
        if reste == 0 { return "Forfait de \(forfait) photos terminé" }
        return "Il reste \(reste) photo\(reste > 1 ? "s" : "") sur \(forfait)"
    }
}
