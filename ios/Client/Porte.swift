import SwiftUI

/// Ouverture de l'application : le compte d'abord, puis l'accord du serveur. Compte coupé ou appareil retiré : rien ne s'ouvre.
/// Le serveur commande : sans un compte en règle (payé, dans la limite des appareils), l'application reste fermée.
@MainActor
final class Porte: ObservableObject {
    static let partage = Porte()
    enum Etat: Equatable { case attente, compte, erreur(String), ouverte }
    @Published private(set) var etat: Etat = .attente
    private var enCours = false
    private static let cle = "porte.derniereOuverture"

    func ouvrir() async {
        guard etat != .ouverte, !enCours else { return }
        guard Compte.partage.inscrit else { etat = .compte; return }
        enCours = true; defer { enCours = false }
        etat = .attente
        do {
            try await Compte.partage.verifierAcces()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.cle)
            etat = .ouverte
        } catch let f as Compte.Ferme {
            UserDefaults.standard.removeObject(forKey: Self.cle)
            etat = f.reconnecter ? .compte : .erreur(f.texte)
        } catch {
            // Pas de réseau : on garde l'accès ouvert 24 h après la dernière vérification réussie, pour ne pas bloquer une prestation.
            let t = UserDefaults.standard.double(forKey: Self.cle)
            if !Compte.partage.coupe, t > 0, Date().timeIntervalSince1970 - t < 86400 { etat = .ouverte }
            else { etat = .erreur("Connecte-toi à Internet pour ouvrir l'application, puis réessaie.") }
        }
    }
    func changerDeCompte() { etat = .compte }
}

struct PorteView: View {
    @ObservedObject var porte = Porte.partage
    @State private var qr: String?

    var body: some View {
        Group {
            switch porte.etat {
            case .attente, .ouverte: VStack(spacing: 18) { ProgressView(); Text("Ouverture…").foregroundColor(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .compte: NavigationStack { InscriptionView(qrRecu: qr) { Task { await porte.ouvrir() } } }.id(qr)
            case .erreur(let t):
                VStack(spacing: 18) {
                    Image(systemName: "lock.fill").font(.largeTitle).foregroundColor(.secondary)
                    Text(t).multilineTextAlignment(.center)
                    Button("Réessayer") { Task { await porte.ouvrir() } }.buttonStyle(.borderedProminent)
                    Button("Changer de compte") { porte.changerDeCompte() }
                }.padding(30).frame(maxWidth: 480, maxHeight: .infinity)
            }
        }
        .task { await porte.ouvrir() }
        .onOpenURL { u in if let c = Compte.codeQR(u.absoluteString), !Compte.partage.inscrit { qr = c } }
    }
}
