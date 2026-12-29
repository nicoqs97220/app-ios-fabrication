import SwiftUI
import UIKit

/// Photos d'un photographe : reçues par le câble, mises dans l'événement, puis envoyées dans la galerie.
@MainActor
final class Reception: ObservableObject {
    @Published private(set) var recues = 0
    @Published private(set) var derniere: UIImage?
    @Published private(set) var message: String?

    /// Le cadre seulement : on ne retire pas le fond et on ne retouche pas le travail d'un photographe.
    private static func cadreSeul(_ e: EvenementLocal) -> StylePhoto {
        var s = e.stylePhoto
        s.retouche = RetouchePhoto()
        s.filtre = .original
        return s
    }

    /// Certains appareils complètent le fichier avec des octets vides après la fin de la photo.
    nonisolated static func sansRemplissage(_ d: Data) -> Data {
        guard d.last == 0, let i = d.lastIndex(where: { $0 != 0 }) else { return d }
        return Data(d[d.startIndex...i])
    }

    func traiter(_ recue: Data, _ evenement: EvenementLocal, avecCadre: Bool) async {
        guard Marque.ouvert() else { message = "Ta durée est terminée : les nouvelles photos ne sont plus mises dans la galerie."; return }
        let maximum = Marque.reglages.photos_max
        if maximum > 0 && CompteurPhotos.utilisees(evenement.dossier) >= maximum { message = "Cet événement a atteint son maximum de \(maximum) photos."; return }
        let sortie = evenement.prochaineSortie(type: .photo), style = Self.cadreSeul(evenement)
        do {
            let petite = try await Task.detached(priority: .userInitiated) { () -> UIImage? in
                let d = Self.sansRemplissage(recue)
                if avecCadre {
                    try MontagePhoto.composer(photos: [d], style: style, vers: sortie)
                } else {
                    // Photo entière, redressée, assez grande pour un tirage A4 ; l'original reste sur la carte.
                    guard let j = MontagePhoto.reduire(d, cote: 3000) else { throw ErreurMontage.message("Photo illisible.") }
                    try FileManager.default.createDirectory(at: sortie.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try j.write(to: sortie, options: .atomic)
                }
                return Vignettes.image(sortie, cote: 900)
            }.value
            recues += 1
            derniere = petite
            message = nil
            Journal.ajouter(evenement.dossier, "Photo du photographe : \(sortie.lastPathComponent)")
            EnvoisEnAttente.partage.relancer()
        } catch { message = "Une photo n'a pas pu être enregistrée : \(error.localizedDescription)" }
    }
}

/// « Mode photographe » : l'appareil photo est branché, chaque photo prise part toute seule dans la galerie.
struct PhotographeView: View {
    let evenement: EvenementLocal
    @Environment(\.dismiss) private var fermer
    @ObservedObject private var appareil = AppareilPhotoUSB.partage
    @ObservedObject private var envois = EnvoisEnAttente.partage
    @StateObject private var reception = Reception()
    @AppStorage("photographeCadre") private var avecCadre = false
    @State private var ecranNoir = false
    @State private var rapport: String?

    private var cadrePossible: Bool { evenement.stylePhoto.format.poses == 1 }

    var body: some View {
        NavigationStack {
            List {
                Section { etat }
                if appareil.brutesDeSuite >= 2 {
                    Section {
                        Label("L'appareil n'envoie que du RAW. Dans son menu, mets la qualité sur JPEG, ou sur RAW + JPEG.", systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    }
                }
                if let m = reception.message { Section { Text(m).foregroundColor(.orange) } }
                Section {
                    LabeledContent("Photos reçues", value: "\(reception.recues)").font(.title3.bold())
                    let attente = envois.videosNonEnvoyees(dans: evenement.dossier).count
                    if attente > 0 {
                        Label("\(attente) en attente d'envoi" + (envois.reseau ? "" : " (pas de réseau)"), systemImage: "arrow.up.circle").foregroundColor(.orange)
                    } else if reception.recues > 0 {
                        Label("Tout est en ligne", systemImage: "checkmark.circle").foregroundColor(.green)
                    }
                    if let i = reception.derniere {
                        Image(uiImage: i).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 340).accessibilityLabel("Dernière photo reçue")
                    }
                }
                if let lien = Galerie.lienGalerie(evenement: evenement.dossier), let q = Galerie.qr(lien) {
                    Section {
                        VStack(spacing: 8) {
                            Image(uiImage: q).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 220).padding(8).background(Color.white).cornerRadius(8)
                            Text("Les invités scannent ce QR code et retrouvent toutes les photos.").font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                Section {
                    if cadrePossible { Toggle("Mettre le cadre de l'événement", isOn: $avecCadre) }
                    Button { ecranNoir = true } label: { LigneLegende("Écran noir", "moon.fill", "Pour ranger l'\(Appareil.nom) dans une poche sans rien toucher. Les photos continuent d'arriver.") }
                } footer: {
                    Text(cadrePossible ? "Sans le cadre, la photo part entière. Avec le cadre, elle est recadrée au format de l'événement." : "La photo part entière.")
                }
                Section {
                    DisclosureGroup("Réglages selon la marque") {
                        Group {
                            Text("**Canon** : Aucun mode USB à choisir. Coupe le Wi-Fi de l'appareil : sur plusieurs modèles, il bloque le câble.")
                            Text("**Nikon** : Aucun mode USB à choisir sur les modèles récents. S'il apparaît comme une clé USB, mets son option USB sur MTP/PTP.")
                            Text("**Sony** : Dans le menu USB, choisis « PC à distance » (ou « Prise de vue à distance »). Enregistre sur l'appareil ET sur l'ordinateur, pour garder tes photos sur la carte.")
                            Text("**Fujifilm** : Mode de connexion : « USB TETHER SHOOTING AUTO ». Fais une photo d'essai et vérifie qu'elle est aussi sur la carte : selon le réglage, elle peut ne pas y aller.")
                            Text("**Autre marque** : Choisis le mode USB « PTP », « MTP » ou « ordinateur », jamais « stockage » ni « webcam ».")
                            Text("**L'appareil n'est pas trouvé** : prends un câble qui transmet les données, pas un câble de charge. Dans Réglages, Confidentialité et sécurité, regarde « Accessoires filaires ». Puis éteins et rallume l'appareil photo.")
                        }
                        .font(.footnote)
                    }
                    DisclosureGroup("Détails du branchement") {
                        ForEach(Array(appareil.lignes.suffix(20).enumerated()), id: \.offset) { _, l in Text(l).font(.caption.monospaced()) }
                        Button("Envoyer le rapport à 360 FWI") {
                            appareil.envoyerRapport { ok in DispatchQueue.main.async { rapport = ok ? "Rapport envoyé." : "Rapport pas envoyé : vérifie Internet." } }
                        }
                        if let rapport { Text(rapport).font(.footnote) }
                    }
                }
            }
            .modifier(FondLogo())
            .navigationTitle("Mode photographe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Terminer") { fermer() } } }
        }
        .overlay {
            if ecranNoir {
                ZStack(alignment: .bottom) {
                    Color.black
                    Text("Garde le doigt appuyé pour revenir").font(.footnote).foregroundColor(Color(white: 0.3)).padding(.bottom, 60)
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 1.2) { ecranNoir = false }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Écran noir, garde le doigt appuyé pour revenir")
            }
        }
        .statusBarHidden(ecranNoir)
        .interactiveDismissDisabled()
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            appareil.ecouter(true)
            #if DEBUG
            essaiSansCable()
            #endif
        }
        .onDisappear { appareil.ecouter(false) }
        .task { await appareil.recevoir { await reception.traiter($0, evenement, avecCadre: avecCadre && cadrePossible) } }
    }

    #if DEBUG
    /// Essai au doigt (variable CABLE) : le faux appareil se branche, puis prend trois photos.
    private func essaiSansCable() {
        guard let c = ProcessInfo.processInfo.environment["CABLE"], let u = URL(string: c) else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            _ = try? await URLSession.shared.data(from: u.appendingPathComponent("marque/canon"))
            await appareil.brancherFaux(u.appendingPathComponent("ptp"), marque: 0x04A9, nom: "Canon EOS 2000D")
            for _ in 0..<3 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                _ = try? await URLSession.shared.data(from: u.appendingPathComponent("photo"))
            }
        }
    }
    #endif

    @ViewBuilder private var etat: some View {
        switch appareil.etat {
        case .pret:
            Label("\(appareil.nom) : prends tes photos, elles arrivent ici toutes seules.", systemImage: "checkmark.circle.fill").foregroundColor(.green)
        case .connexion:
            HStack { ProgressView(); Text("Appareil trouvé, connexion… Avec une carte pleine, c'est plus long.") }
        case .refuse:
            VStack(alignment: .leading, spacing: 8) {
                Text(AppareilPhotoUSB.texteRefus)
                Button("Ouvrir les réglages") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            }
        case .erreur(let m):
            Text(m).foregroundColor(.orange)
            Button("Chercher à nouveau") { appareil.relancer() }
        case .absent:
            HStack { ProgressView(); Text("Je cherche l'appareil photo…") }
            Label("Règle la qualité des photos sur JPEG, ou RAW + JPEG.", systemImage: "1.circle")
            Label("Branche le câble de l'appareil photo. Prise Lightning : passe par l'adaptateur appareil photo d'Apple.", systemImage: "2.circle")
            Label("Allume l'appareil, puis touche « Autoriser » si l'\(Appareil.nom) le demande.", systemImage: "3.circle")
        }
    }
}
