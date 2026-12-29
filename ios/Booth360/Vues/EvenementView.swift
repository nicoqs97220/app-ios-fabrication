import SwiftUI
import UIKit
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers

struct VideoFichier: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// Vidéo choisie dans la photothèque, copiée dans un fichier temporaire.
struct VideoTransferable: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { recu in
            let ext = recu.file.pathExtension.isEmpty ? "mov" : recu.file.pathExtension
            let copie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: recu.file, to: copie)
            return VideoTransferable(url: copie)
        }
    }
}

struct EvenementView: View {
    @ObservedObject var acces = Acces.partage
    @State var fenetre: FenetreEvenement?
    @EnvironmentObject var bibliotheque: Bibliotheque
    @EnvironmentObject var ble: GoProBLE
    @EnvironmentObject var wifi: GoProWiFi

    let depart: EvenementLocal
    /// Toujours la version à jour (après une modification ou un import qui l'a mis à jour).
    private var evenement: EvenementLocal { bibliotheque.evenement(id: depart.id) ?? depart }
    @State var formulaire: FormulaireOuvert?
    @State var journal: VideoFichier?
    @State var referenceCopiee = false

    @AppStorage("source") var sourceBrute = SourcePrise.gopro.rawValue
    @State var sorties: [URL] = []
    @State var seanceOuverte = false
    @State var connexion = false
    @State var dslrOuvert = false
    @State var accesDemande = false
    @State var demo = false
    @State var photographe = false
    @State var choixPhoto: PhotosPickerItem?
    @State var videoImportee: URL?
    @State var chargementPhoto = false
    @State var videoOuverte: VideoFichier?
    @State var aRetirer: URL?
    @State var erreurRetrait: String?
    @State var erreur: String?
    @State var clotureOuverte = false
    @State var diaporama = false
    @State var nbReponses = 0
    @State var viderOuvert = false
    @State var effacement = false
    @State var cloture: Cloture.Info?
    @ObservedObject var envois = EnvoisEnAttente.partage
    @State var typeChoisi: TypeSeance?
    @AppStorage("cameraAvant") var cameraAvant = true
    @State var choixImage: PhotosPickerItem?

    private var texteCloture: String {
        guard let cloture else {
            return "Clôturer : tout est envoyé et vérifié en ligne, puis tu choisis de garder les vidéos sur l'\(Appareil.nom) ou de les effacer pour libérer de la place."
        }
        if sorties.isEmpty { return "" }
        if cloture.par == "PC" {
            return "Clôturé sur le PC : l'app envoie les dernières vidéos, vérifie qu'elles sont en ligne, puis les efface toute seule. Garde l'app ouverte avec du réseau."
        }
        return "Événement clôturé. Les effacer libère de la place sur l'\(Appareil.nom) : l'app vérifie d'abord que chaque vidéo est bien en ligne."
    }

    /// L'app client n'a pas la GoPro : sans choix enregistré, c'est la caméra de l'appareil.
    private var source: SourcePrise {
        let s = SourcePrise(rawValue: sourceBrute) ?? .gopro
        return Marque.sources.contains(s) ? s : .iphone
    }
    /// Type de la prochaine séance : celui choisi parmi les types cochés de l'événement.
    private var type: TypeSeance {
        let ts = r.typesSeance
        if let t = typeChoisi, ts.contains(t) { return t }
        return ts[0]
    }
    /// La photo se prend avec l'iPhone (la GoPro en photo viendra plus tard).
    /// Le DSLR fait seulement les photos : pour le reste, on revient à la caméra habituelle.
    private var sourceEffective: SourcePrise {
        if source == .dslr && type != .photo { return type == .video360 ? .gopro : .iphone }
        return type == .photo && source == .gopro ? .iphone : source
    }
    /// Caméra avant pour photo, boomerang et GIF (les invités se voient) ; la vidéo 360 reste à l'arrière.
    private var avant: Bool { type != .video360 && cameraAvant }
    private var r: Evenement { evenement.reglages }

    var body: some View {
        List {
            if let fin = Marque.finAcces() { Section { TempsRestant(fin: fin) } }
            if r.forfaitPhotos != nil && r.typesSeance.contains(.photo) {
                Section { CompteurVue(dossier: evenement.dossier, forfait: r.forfaitPhotos) }
            }
            // Demande de NicosS (28/12/2026) : la galerie de tout l'événement doit se voir du premier coup d'œil.
            if let g = Galerie.lienGalerie(evenement: evenement.dossier), let u = URL(string: g) {
                Section {
                    Link(destination: u) { LigneLegende("Voir toutes les photos", "photo.stack", "Ouvre la page Internet avec tout ce qui a été pris pendant l'événement.") }
                    Button { fenetre = .qr } label: { LigneLegende("QR code de la galerie", "qrcode", "À montrer ou à imprimer : les invités le scannent et retrouvent toutes les photos.") }
                    ShareLink(item: u) { LigneLegende("Envoyer le lien aux invités", "square.and.arrow.up", "Par WhatsApp, SMS ou mail.") }
                } header: {
                    Text("Galerie de l'événement")
                } footer: {
                    Text(Marque.client ? "Toutes les photos de l'événement au même endroit : un seul lien, un seul QR code, pour tous les invités. La page s'ouvre dès la première photo envoyée." : "Photos, vidéos et livre d'or au même endroit : un seul lien, un seul QR code. La page s'ouvre dès le premier envoi.")
                }
            }

            Section {
                if let ref = r.reference {
                    Button {
                        UIPasteboard.general.string = ref
                        referenceCopiee = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { referenceCopiee = false }
                    } label: {
                        LabeledContent("Référence") {
                            Text(referenceCopiee ? "Copiée" : ref).font(.body.monospaced())
                        }
                    }
                    .foregroundColor(.primary)
                }
                LabeledContent("Date", value: r.dateTexte)
                LabeledContent("Types", value: r.typesSeance.map(\.titre).joined(separator: " · "))
                if r.typesSeance.contains(.photo) {
                    LabeledContent("Format photo", value: r.formatDesPhotos.titre)
                }
                LabeledContent("Cadre", value: r.cadre ?? "aucun")
                LabeledContent("Temps avant la prise", value: String(format: "%g s", r.capture.compteAReboursS))
                if !Marque.client && r.typesSeance.contains(where: { $0 == .video360 || $0 == .boomerang }) {
                LabeledContent("Musique", value: r.musique?.fichier ?? "aucune (vidéo muette)")
                }
                if !Marque.client && r.typesSeance.contains(.video360) {
                LabeledContent("Prise", value: String(format: "%g s", r.capture.dureeS))
                Text(r.resumeMontage)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                }
                if !Marque.client, let alerte = ExpirationApp.alerte(pour: r.dateEvenement) {
                    Label(alerte, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            }

            Section {
                if r.typesSeance.contains(.photo) || !r.typesSeance.compactMap({ evenement.urlCadre(pour: $0) }).isEmpty {
                    Button {
                        fenetre = .cadre
                    } label: {
                        LigneLegende(r.typesSeance.contains(.photo) ? "Aperçu des photos et cadres" : "Voir le cadre", "photo.on.rectangle", "Montre à quoi ressemblera le résultat, sans prendre de photo.")
                    }
                }
                Button { diaporama = true } label: { LigneLegende("Diaporama sur cet \(Appareil.nom)", "play.rectangle", "Les photos défilent en grand ici, même sans Internet.") }
                if Galerie.lienDiaporama(evenement: evenement.dossier) != nil {
                    Button { fenetre = .tele } label: { LigneLegende("Diaporama sur une télé ou un ordinateur", "tv", "Donne un lien à ouvrir sur le grand écran : les photos y défilent toutes seules.") }
                }
                if acces.complet && (r.questions?.isEmpty == false || nbReponses > 0) {
                    Button { fenetre = .reponses } label: { LigneLegende("Réponses au questionnaire (\(nbReponses))", "list.bullet.clipboard", "Ce que les invités ont répondu ; tu peux l'envoyer en tableau.") }
                }
            }

            Section {
                if let cloture {
                    Label("Clôturé le \(cloture.date.formatted(date: .abbreviated, time: .shortened))" + (cloture.videosEffacees ? " · vidéos effacées de l'\(Appareil.nom)" : ""),
                          systemImage: "checkmark.seal.fill")
                        .foregroundColor(.green)
                    let attente = envois.videosNonEnvoyees(dans: evenement.dossier).count
                    if attente > 0 {
                        Label("\(attente) fichier\(attente > 1 ? "s" : "") en attente d'envoi" + (envois.reseau ? " (envoi en cours)" : " (pas de réseau)"),
                              systemImage: "arrow.up.circle")
                            .foregroundColor(.orange)
                    }
                    if let g = Galerie.lienGalerie(evenement: evenement.dossier) {
                        Link("Ouvrir la galerie en ligne", destination: URL(string: g)!)
                    }
                } else {
                    let attente = envois.videosNonEnvoyees(dans: evenement.dossier).count
                    let clients = EnvoisClients.restants(evenement.dossier).count
                    if attente > 0 {
                        Label("\(attente) fichier\(attente > 1 ? "s" : "") en attente d'envoi" + (envois.reseau ? " (envoi en cours)" : " (pas de réseau)"),
                              systemImage: "arrow.up.circle")
                            .foregroundColor(.orange)
                    } else if !sorties.isEmpty {
                        Label("Tout est en ligne", systemImage: "checkmark.circle")
                            .foregroundColor(.green)
                    } else {
                        Text("Rien à envoyer pour l'instant.").foregroundColor(.secondary)
                    }
                    if clients > 0 {
                        Label("\(clients) envoi\(clients > 1 ? "s" : "") client à confirmer", systemImage: "person.crop.circle.badge.clock")
                            .foregroundColor(.orange)
                    }
                }
            } header: {
                Text("Envois")
            }

            Section {
                if acces.complet {
                Button {
                    formulaire = FormulaireOuvert(mode: .modifier(evenement))
                } label: {
                    LigneLegende(Marque.client ? "Modifier (cadre, nom…)" : "Modifier (cadre, musique, nom…)", "pencil", Marque.client ? "Nom, date, cadre, format des photos, temps avant la prise." : "Nom, date, cadre, musique, format des photos, temps avant la prise.")
                }
                .disabled(cloture != nil)
                Button {
                    formulaire = FormulaireOuvert(mode: .copie(evenement))
                } label: {
                    LigneLegende("Dupliquer cet événement", "plus.square.on.square", "Crée un nouvel événement avec les mêmes réglages. Les photos ne sont pas copiées.")
                }
                }
                if !Marque.client { Button {
                    journal = VideoFichier(url: Journal.copiePourEnvoi(evenement))
                } label: {
                    LigneLegende("Envoyer le journal (dépannage)", "doc.text", "Un fichier texte qui aide à comprendre une panne.")
                } }
            } header: {
                Text("Gérer")
            } footer: {
                if !acces.complet { Text("Mode hôtesse : les réglages de l'événement ne se modifient pas ici.") }
            }

            if r.typesSeance.count > 1 {
                Section("Type de séance") {
                    Picker("Type", selection: Binding(get: { type }, set: { typeChoisi = $0 })) {
                        ForEach(r.typesSeance) { t in
                            Text(t.titre).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section("Caméra") {
                Picker("Caméra", selection: Binding(get: { source == .dslr ? sourceEffective.rawValue : source.rawValue },
                                                    set: { sourceBrute = $0 })) {
                    ForEach(Marque.sources.filter { $0 != .dslr || type == .photo }) { s in
                        Text(s.titre).tag(s.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                if type == .photo && source == .gopro {
                    Text("Photo : avec l'appareil photo de l'\(Appareil.nom) (la GoPro en photo viendra plus tard).")
                        .font(.footnote).foregroundColor(.secondary)
                }
                if sourceEffective == .iphone && type != .video360 {
                    Toggle("Caméra avant (les invités se voient)", isOn: $cameraAvant)
                }
                if sourceEffective == .dslr {
                    Button {
                        dslrOuvert = true
                    } label: {
                        EtatDSLRLigne()
                    }
                }
                if sourceEffective == .gopro {
                    Button {
                        connexion = true
                    } label: {
                        EtatGoProLigne()
                    }
                }
            }

            if r.typesSeance.contains(.photo) {
                Section {
                    LigneImprimante()
                } header: {
                    Text("Impression")
                } footer: {
                    Text("Imprimante compatible AirPrint, sur le même Wi-Fi que cet \(Appareil.nom).")
                }
            }

            Section {
                if sourceEffective == .photo && type == .photo {
                    PhotosPicker(selection: $choixImage, matching: .images) {
                        HStack {
                            if chargementPhoto { ProgressView() }
                            Label("Choisir une photo et la cadrer", systemImage: "photo")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .disabled(chargementPhoto)
                } else if sourceEffective == .photo {
                    PhotosPicker(selection: $choixPhoto, matching: .videos) {
                        HStack {
                            if chargementPhoto { ProgressView() }
                            Label("Choisir une vidéo et la monter", systemImage: "film")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .disabled(chargementPhoto)
                } else {
                    Button(action: lancer) {
                        VStack(spacing: 2) {
                            Text("Lancer").font(.largeTitle.bold())
                            if r.typesSeance.count > 1 || type != .video360 {
                                Label(type.titre, systemImage: type.icone).font(.headline)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 80)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowInsets(EdgeInsets())
                    if Marque.client && !Marque.ouvert() {
                        Button { lancerDemo() } label: {
                            LigneLegende("Essayer en démo, gratuitement", "sparkles", "Tout marche pour de vrai, mais la photo est petite et couverte de logos. Elle n'est pas gardée.")
                        }
                    }
                }
            }
            .disabled(cloture != nil)   // événement clôturé : plus de nouvelles prises

            // Demande de NicosS (29/12/2026) : un photographe garde son appareil, ses photos arrivent ici par le câble.
            if r.typesSeance.contains(.photo) && Marque.autorise(.photo) && cloture == nil {
                Section {
                    Button { if Marque.ouvert() { photographe = true } else { accesDemande = true } } label: {
                        LigneLegende("Mode photographe", "camera.badge.ellipsis", "Branche ton appareil photo avec un câble. Chaque photo que tu prends arrive ici et part dans la galerie des invités.")
                    }
                }
            }

            Section("Photos et vidéos de l'événement (\(sorties.count))") {
                if sorties.isEmpty {
                    Text("Pas encore de photo ni de vidéo.").foregroundColor(.secondary)
                }
                ForEach(sorties, id: \.self) { url in
                    Button {
                        videoOuverte = VideoFichier(url: url)
                    } label: {
                        LigneVideo(url: url)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            aRetirer = url
                        } label: {
                            Label("Supprimer", systemImage: "trash")
                        }
                    }
                }
            }

            // Clôture : ouverte à tous les accès (hôtesse comme administrateur), tout en bas de la galerie.
            Section {
                if cloture == nil {
                    Button {
                        clotureOuverte = true
                    } label: {
                        Label("Clôturer l'événement", systemImage: "checkmark.seal")
                            .font(.headline)
                    }
                } else if !sorties.isEmpty {
                    Button(role: .destructive) {
                        viderOuvert = true
                    } label: {
                        HStack {
                            if effacement { ProgressView() }
                            Label(effacement ? "Vérification en ligne…" : "Effacer les vidéos de l'\(Appareil.nom)", systemImage: "trash")
                        }
                    }
                    .disabled(effacement)
                }
            } footer: {
                Text(texteCloture)
            }
        }
        .modifier(FondLogo())
        .navigationTitle(r.nom)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            sorties = bibliotheque.sorties(de: evenement)
            cloture = Cloture.info(evenement.dossier)
            nbReponses = Reponses.lire(evenement.dossier).count
            EvenementsEnLigne.partage.actualiserSiAncien()
        }
        .onReceive(EvenementsEnLigne.partage.$liste) { _ in
            // Clôturé sur le PC ou un autre téléphone : le bouton « Lancer » se ferme tout de suite.
            if cloture == nil, let c = Cloture.info(evenement.dossier) { cloture = c }
        }
        .onReceive(SuiviCloture.partage.$version) { _ in
            // Clôture du PC : vidéos vérifiées en ligne puis effacées de ce téléphone.
            guard let c = Cloture.info(evenement.dossier), c.videosEffacees != cloture?.videosEffacees else { return }
            cloture = c
            sorties = bibliotheque.sorties(de: evenement)
        }
        .sheet(isPresented: $clotureOuverte, onDismiss: {
            sorties = bibliotheque.sorties(de: evenement)
            cloture = Cloture.info(evenement.dossier)
        }) {
            ClotureView(evenement: evenement) {
                cloture = Cloture.info(evenement.dossier)
            }
        }
        .onChange(of: choixPhoto) { item in
            guard let item else { return }
            chargementPhoto = true
            Task {
                do {
                    let video = try await item.loadTransferable(type: VideoTransferable.self)
                    await MainActor.run {
                        chargementPhoto = false
                        choixPhoto = nil
                        if let video {
                            videoImportee = video.url
                            ouvrirImportee()
                        }
                    }
                } catch {
                    await MainActor.run {
                        chargementPhoto = false
                        choixPhoto = nil
                        erreur = "Vidéo illisible : \(error.localizedDescription)"
                    }
                }
            }
        }
        .onChange(of: choixImage) { item in
            guard let item else { return }
            chargementPhoto = true
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    chargementPhoto = false
                    choixImage = nil
                    if let data {
                        let f = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
                        do {
                            try data.write(to: f)
                            videoImportee = f
                            ouvrirImportee()
                        } catch {
                            erreur = "Photo illisible : \(error.localizedDescription)"
                        }
                    } else {
                        erreur = "Cette photo n'a pas pu être lue."
                    }
                }
            }
        }
        // Chaque plein écran sur son propre support (EmptyView) : plusieurs .fullScreenCover sur une même vue ne s'ouvrent pas de façon fiable sous SwiftUI.
        .background(EmptyView().fullScreenCover(isPresented: $diaporama) { DiaporamaView(evenement: evenement) })
        .background(EmptyView().fullScreenCover(isPresented: $photographe, onDismiss: { sorties = bibliotheque.sorties(de: evenement) }) { PhotographeView(evenement: evenement) })
        .sheet(item: $fenetre, onDismiss: { nbReponses = Reponses.lire(evenement.dossier).count }) { f in
            if f == .reponses { ReponsesView(evenement: evenement) } else { NavigationStack {
                ScrollView {
                    VStack(spacing: 16) {
                        switch f {
                        case .qr:
                            if let lien = Galerie.lienGalerie(evenement: evenement.dossier) {
                                BlocQREtLien(titre: r.nom, lien: lien,
                                             message: "\(Marque.client ? "Vos photos" : "Vos photos, vidéos et livre d'or") \(Marque.signature) « \(r.nom) » : scannez le QR code ou ouvrez ce lien.")
                            }
                        case .tele:
                            if let l = Galerie.lienDiaporama(evenement: evenement.dossier) { DiaporamaTeleView(nom: r.nom, lien: l) }
                        case .reponses:
                            EmptyView()
                        case .cadre:
                            if r.typesSeance.contains(.photo) {
                                Text("Photo : " + r.formatDesPhotos.titre).font(.subheadline.bold())
                                ApercuFeuille(style: evenement.stylePhoto).frame(maxHeight: 520)
                            }
                            ForEach(r.typesSeance.filter { $0 != .photo && evenement.urlCadre(pour: $0) != nil }) { t in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(t.titre).font(.subheadline.bold())
                                    if let u = evenement.urlCadre(pour: t), let img = Vignettes.image(u, cote: 420) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(maxWidth: .infinity, maxHeight: 520)
                                            .background(Color(white: 0.85))
                                            .cornerRadius(8)
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                }
                .navigationTitle(f == .qr ? "Galerie de l'événement" : f == .tele ? "Diaporama sur grand écran" : "Aperçu")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button { fenetre = nil } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                            .accessibilityLabel("Fermer")
                    }
                }
            } }
        }
        .background(EmptyView().fullScreenCover(isPresented: $seanceOuverte, onDismiss: {
            nbReponses = Reponses.lire(evenement.dossier).count
            sorties = bibliotheque.sorties(de: evenement)
            bibliotheque.recharger()
            EvenementsEnLigne.partage.actualiserSiAncien()
            EvenementsEnLigne.partage.verifierClotures()
        }) {
            SeanceView(evenement: evenement, type: type, source: sourceEffective, avant: avant,
                       videoImportee: sourceEffective == .photo ? videoImportee : nil, demo: demo)
                .environmentObject(ble)
                .environmentObject(wifi)
        })
        .sheet(isPresented: $connexion) {
            ConnexionGoProView(quandPret: {
                connexion = false
                // Lance la séance une fois la feuille fermée.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { seanceOuverte = true }
            }, quandPlusTard: nil)
            .environmentObject(ble)
            .environmentObject(wifi)
        }
        .sheet(isPresented: $accesDemande) { Marque.ecranAcces() }
        .sheet(isPresented: $dslrOuvert) {
            ConnexionDSLRView(quandPret: cloture != nil ? nil : {
                dslrOuvert = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { seanceOuverte = true }
            }, fermer: { dslrOuvert = false })
        }
        .confirmationDialog("Supprimer de la galerie ?", isPresented: Binding(get: { aRetirer != nil }, set: { if !$0 { aRetirer = nil } }),
                            titleVisibility: .visible) {
            Button("Oui, supprimer", role: .destructive) {
                guard let u = aRetirer else { return }
                aRetirer = nil
                Task {
                    do {
                        try await Galerie.retirer(u)
                    } catch {
                        await MainActor.run { erreurRetrait = error.localizedDescription }
                    }
                    await MainActor.run { sorties = bibliotheque.sorties(de: evenement) }
                }
            }
            Button("Non", role: .cancel) { aRetirer = nil }
        } message: {
            Text("Le client ne la verra plus dans la galerie. \(Marque.client ? "" : "Elle reste gardée dans le stockage de 360 FWI.")")
        }
        .confirmationDialog("Effacer les vidéos de l'\(Appareil.nom) ?", isPresented: $viderOuvert, titleVisibility: .visible) {
            Button("Oui, effacer", role: .destructive) {
                effacement = true
                Task { @MainActor in
                    do { try await Cloture.effacerApresVerification(evenement) } catch let e { erreur = e.localizedDescription }
                    effacement = false
                    sorties = bibliotheque.sorties(de: evenement)
                    cloture = Cloture.info(evenement.dossier)
                }
            }
            Button("Non", role: .cancel) {}
        } message: {
            Text("Elles restent dans la galerie en ligne (30 jours). Sur l'\(Appareil.nom), elles seront effacées.")
        }
        .alert("Suppression impossible", isPresented: Binding(get: { erreurRetrait != nil }, set: { if !$0 { erreurRetrait = nil } })) {
            Button("OK", role: .cancel) { erreurRetrait = nil }
        } message: {
            Text(erreurRetrait ?? "")
        }
        .sheet(item: $videoOuverte, onDismiss: {
            sorties = bibliotheque.sorties(de: evenement)
            EvenementsEnLigne.partage.verifierClotures()
        }) { v in
            ResultatView(video: v.url, terminer: { videoOuverte = nil })
                .padding()
                .preferredColorScheme(.dark)
        }
        .sheet(item: $formulaire) { f in
            NouvelEvenementView(mode: f.mode)
                .environmentObject(bibliotheque)
        }
        .sheet(item: $journal) { j in
            PartageFichier(url: j.url).ignoresSafeArea()
        }
        .alert(Marque.app, isPresented: Binding(get: { erreur != nil }, set: { if !$0 { erreur = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(erreur ?? "")
        }
    }

    /// Photo choisie dans le téléphone : démo tant qu'aucune durée n'est en cours.
    private func ouvrirImportee() {
        demo = Marque.client && !Marque.ouvert()
        if demo && !Marque.demoPossible() { accesDemande = true; return }
        seanceOuverte = true
    }

    private func lancerDemo() {
        guard Marque.demoPossible() else { accesDemande = true; return }
        guard Marque.autorise(type) else { erreur = "« \(type.titre) » n'est pas disponible en ce moment."; return }
        demo = true; seanceOuverte = true
    }

    private func lancer() {
        guard Marque.ouvert() else { accesDemande = true; return }
        demo = false
        guard Marque.autorise(type) else { erreur = "« \(type.titre) » n'est pas disponible en ce moment."; return }
        let maximum = Marque.reglages.photos_max
        if maximum > 0 && CompteurPhotos.utilisees(evenement.dossier) >= maximum { erreur = "Cet événement a atteint son maximum de \(maximum) photos."; return }
        if sourceEffective == .gopro && !(ble.estPrete && wifi.joignable) {
            connexion = true  // écran de connexion d'abord, la séance suit quand c'est prêt
        } else if sourceEffective == .dslr && !AppareilPhotoUSB.partage.estPret {
            dslrOuvert = true
        } else {
            seanceOuverte = true
        }
    }
}

struct LigneVideo: View {
    let url: URL

    var body: some View {
        HStack(spacing: 12) {
            // Photo et GIF : le fichier lui-même ; vidéo : sa vignette .jpg.
            let apercu = TypeSeance.estImage(url) ? url : url.deletingPathExtension().appendingPathExtension("jpg")
            if let image = Vignettes.image(apercu, cote: 80) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 45, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.2))
                    .frame(width: 45, height: 80)
            }
            VStack(alignment: .leading, spacing: 2) {
                Label(TypeSeance.de(url).titre, systemImage: TypeSeance.de(url).icone)
                    .font(.caption).foregroundColor(.secondary)
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.subheadline.monospacedDigit())
                    .foregroundColor(.primary)
            }
        }
    }
}

/// Feuille du formulaire (modifier / copier) ouverte depuis l'événement.
struct FormulaireOuvert: Identifiable {
    let mode: NouvelEvenementView.Mode
    let id = UUID()
}

/// Feuille de partage iOS pour un fichier (journal de l'événement).
struct PartageFichier: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Fenêtre ouverte depuis l'événement (QR code de la galerie ou aperçu du cadre).
enum FenetreEvenement: String, Identifiable {
    case qr, cadre, reponses, tele
    var id: String { rawValue }
}
