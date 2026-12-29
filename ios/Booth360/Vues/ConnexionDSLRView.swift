import SwiftUI
import UIKit

/// « iPad » ou « iPhone », selon l'appareil qui fait tourner l'app.
enum Appareil {
    static let nom = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" // clair
}

/// Aperçu en direct du Canon, recadré comme la photo finale et en miroir (les invités se voient).
struct ApercuDSLR: View {
    @ObservedObject var direct = AppareilPhotoUSB.partage.direct
    @AppStorage("dslrRotation") var rotation = 0
    var proportion: CGFloat
    var filtre: FiltrePhoto = .original

    var body: some View {
        Color.black
            .aspectRatio(proportion, contentMode: .fit)
            .overlay {
                if let i = direct.image, let c = i.cgImage {
                    Image(uiImage: UIImage(cgImage: filtre.appliquer(c), scale: 1, orientation: orientation))
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(x: -1, y: 1)
                }
            }
            .clipped()
    }

    /// Le Canon tenu debout envoie quand même une image couchée : on la redresse.
    private var orientation: UIImage.Orientation {
        switch rotation {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }
}

/// Ligne d'état du Canon dans l'événement.
struct EtatDSLRLigne: View {
    @ObservedObject var dslr = AppareilPhotoUSB.partage

    var body: some View {
        HStack {
            Image(systemName: dslr.estPret ? "checkmark.circle.fill" : "cable.connector")
                .foregroundColor(dslr.estPret ? .green : .orange)
            Text(dslr.estPret ? "\(dslr.nom) prêt" : "Brancher l'appareil photo")
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundColor(.secondary)
        }
        .foregroundColor(.primary)
    }
}

/// Écran guidé « Appareil photo » : branchement, état, photo d'essai et rapport.
struct ConnexionDSLRView: View {
    @ObservedObject var dslr = AppareilPhotoUSB.partage
    @AppStorage("dslrBouton") var parBouton = false
    @AppStorage("dslrRotation") var rotation = 0
    /// Lance la séance (nil : écran ouvert seulement pour régler).
    var quandPret: (() -> Void)?
    var fermer: () -> Void

    @State var essai: UIImage?
    @State var essaiEnCours = false
    @State var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Allume l'appareil photo.", systemImage: "1.circle")
                    Label("Branche le câble entre l'appareil photo et l'\(Appareil.nom).", systemImage: "2.circle")
                    Label("Si l'\(Appareil.nom) demande une autorisation, touche Autoriser.", systemImage: "3.circle")
                }
                Section("État") {
                    etat
                    if !dslr.estPret && dslr.etat != .connexion {
                        Button("Chercher à nouveau") { dslr.relancer() }
                    }
                }
                if dslr.estPret {
                    if let quandPret {
                        Section {
                            Button(action: quandPret) {
                                Text("Lancer").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 54)
                            }
                            .buttonStyle(.borderedProminent)
                            .listRowInsets(EdgeInsets())
                        }
                    }
                    Section("Essai") {
                        ApercuDSLR(proportion: 1).frame(maxHeight: 320)
                        Button("Tourner l'aperçu") { rotation = (rotation + 90) % 360 }
                        Button {
                            Task { await photoEssai() }
                        } label: {
                            HStack {
                                if essaiEnCours { ProgressView() }
                                Text(essaiEnCours ? (parBouton ? "Appuie sur le bouton de l'appareil…" : "Photo en cours…") : "Faire une photo d'essai")
                            }
                        }
                        .disabled(essaiEnCours)
                        if let essai {
                            Image(uiImage: essai).resizable().scaledToFit().frame(maxHeight: 320)
                        }
                        if let message { Text(message).font(.footnote) }
                    }
                }
                Section {
                    Toggle("Déclencher avec le bouton de l'appareil", isOn: $parBouton)
                } footer: {
                    Text("Désactivé : l'app fait le compte à rebours et déclenche. Activé : quelqu'un appuie sur le bouton de l'appareil et la photo arrive dans l'app.")
                }
                Section("Détails") {
                    ForEach(Array(dslr.lignes.suffix(25).enumerated()), id: \.offset) { _, l in
                        Text(l).font(.caption.monospaced())
                    }
                    Button("Envoyer le rapport à 360 FWI") {
                        dslr.envoyerRapport { ok in
                            DispatchQueue.main.async { message = ok ? "Rapport envoyé." : "Rapport pas envoyé : vérifie Internet." }
                        }
                    }
                    if let message, !dslr.estPret { Text(message).font(.footnote) }
                }
            }
            .navigationTitle("Appareil photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer", action: fermer)
                }
            }
        }
        .task(id: dslr.estPret) {
            dslr.chercher()
            if dslr.estPret { await dslr.demarrerApercu() }
        }
        .onDisappear { Task { await dslr.arreterApercu() } }
    }

    @ViewBuilder private var etat: some View {
        switch dslr.etat {
        case .absent:
            HStack { ProgressView(); Text("Je cherche l'appareil photo…") }
        case .connexion:
            HStack { ProgressView(); Text("Appareil trouvé, connexion… (plus long si la carte est pleine)") }
        case .pret:
            Label("\(dslr.nom) prêt", systemImage: "checkmark.circle.fill").foregroundColor(.green)
        case .refuse:
            VStack(alignment: .leading, spacing: 8) {
                Text(AppareilPhotoUSB.texteRefus)
                Button("Ouvrir les réglages") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            }
        case .erreur(let m):
            Text(m).foregroundColor(.orange)
        }
    }

    private func photoEssai() async {
        essaiEnCours = true
        message = nil
        do {
            let d = try await (parBouton ? dslr.attendreBouton() : dslr.prendre())
            essai = UIImage(data: d)?.preparingThumbnail(of: CGSize(width: 900, height: 600))
            message = "Photo reçue : \(d.count / 1024) Ko."
        } catch is CancellationError {
        } catch {
            message = error.localizedDescription
        }
        await dslr.arreterApercu()
        await dslr.demarrerApercu()
        essaiEnCours = false
    }
}
