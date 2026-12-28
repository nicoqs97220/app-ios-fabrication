import SwiftUI

/// Photos de l'événement qui défilent en plein écran (demande de NicosS, 28/12/2026) : celles de cet appareil,
/// même sans réseau, et celles des autres appareils de l'événement dès qu'elles sont en ligne.
@MainActor
final class Diaporama: ObservableObject {
    @Published private(set) var courante: UIImage?
    @Published private(set) var total = 0
    private(set) var fichiers: [URL] = []
    private var montrees: [String: Int] = [:]
    private var derniere: String?
    private var derniereLecture = Date.distantPast
    let evenement: EvenementLocal

    init(_ e: EvenementLocal) { evenement = e }

    private var reserve: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("diaporama/\(Galerie.identifiant(evenement: evenement.dossier))", isDirectory: true)
    }

    private static func images(_ d: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).filter(TypeSeance.estImage)
    }

    /// Photos finies de cet appareil (les .jpg du dossier sont de simples vignettes de vidéos).
    private var sorties: [URL] { Self.images(evenement.dossierSorties).filter(TypeSeance.estSortie) }

    /// Relit les photos : sur l'appareil à chaque passage, en ligne au plus toutes les 90 secondes.
    func relire() async {
        if Galerie.configuree, Date().timeIntervalSince(derniereLecture) > 90 {
            derniereLecture = Date()
            if let visibles = try? await Galerie.visibles(evenement: evenement.dossier) {
                let ici = Set(sorties.map(Galerie.nomEnLigne))
                for u in Self.images(reserve) where !visibles.contains(u.lastPathComponent) || ici.contains(u.lastPathComponent) { try? FileManager.default.removeItem(at: u) }
                let deja = Set(Self.images(reserve).map(\.lastPathComponent))
                for n in visibles.filter({ ($0.hasSuffix(".jpg") || $0.hasSuffix(".gif")) && !ici.contains($0) && !deja.contains($0) }).prefix(20) {
                    try? await Galerie.telecharger(n, evenement: evenement.dossier, dans: reserve)
                }
            }
        }
        fichiers = sorties + Self.images(reserve)
        total = fichiers.count
    }

    /// La photo la moins montrée passe d'abord (les nouvelles arrivent donc tout de suite), jamais deux fois la même de suite.
    func suivante() async {
        let l = fichiers.filter { fichiers.count == 1 || $0.lastPathComponent != derniere }
        guard let u = l.min(by: { (montrees[$0.lastPathComponent] ?? 0, $1.lastPathComponent) < (montrees[$1.lastPathComponent] ?? 0, $0.lastPathComponent) }) else {
            courante = nil
            return
        }
        let n = u.lastPathComponent
        // Une nouvelle photo commence au niveau des autres : elle ne passe pas en boucle.
        let plancher = fichiers.compactMap { montrees[$0.lastPathComponent] }.min() ?? 0
        montrees[n] = max(montrees[n] ?? 0, plancher) + 1
        derniere = n
        let i = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let d = try? Data(contentsOf: u) else { return nil }
            return MontagePhoto.lire(d, pour: CGSize(width: 1600, height: 1600)).map { UIImage(cgImage: $0) }
        }.value
        if let i { courante = i }
    }
}

struct DiaporamaView: View {
    @Environment(\.dismiss) var fermer
    @StateObject var diaporama: Diaporama
    @State var boutons = true

    init(evenement: EvenementLocal) { _diaporama = StateObject(wrappedValue: Diaporama(evenement)) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let i = diaporama.courante {
                Image(uiImage: i).resizable().scaledToFit().id(ObjectIdentifier(i)).transition(.opacity).ignoresSafeArea()
            } else {
                Text("Les photos s'afficheront ici.").font(.title2).foregroundColor(.white)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { boutons.toggle() }
        .overlay(alignment: .topTrailing) {
            if boutons {
                Button { fermer() } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundColor(.white.opacity(0.8)) }
                    .padding().accessibilityLabel("Fermer le diaporama")
            }
        }
        .statusBarHidden(true)
        .animation(.easeInOut(duration: 0.8), value: diaporama.courante.map(ObjectIdentifier.init))
        .task {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { boutons = false }
            while !Task.isCancelled {
                await diaporama.relire()
                await diaporama.suivante()
                try? await Task.sleep(nanoseconds: diaporama.total == 0 ? 3_000_000_000 : 6_000_000_000)
            }
        }
    }
}
