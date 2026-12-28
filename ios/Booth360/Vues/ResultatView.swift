import SwiftUI
import ImageIO
import AVFAudio
import AVKit
import Photos
import MessageUI

/// Vidéo montée : lecture en boucle, puis « Envoyer au client » comme Touchpix :
/// QR code, WhatsApp, Mail, SMS, AirDrop. Le lien de la vidéo est connu tout de suite,
/// même sans réseau ; la vidéo part dans la galerie par la file d'envoi dès que le réseau revient.
struct ResultatView: View {
    let video: URL
    var avertissements: [String] = []
    var nouvellePrise: (() -> Void)?
    var terminer: () -> Void

    @ObservedObject var envois = EnvoisEnAttente.partage
    @ObservedObject var impression = Impression.partage
    @State var forfait: Int?
    @Environment(\.openURL) var ouvrirURL

    @State var lecteur: AVQueuePlayer?
    @State var boucle: AVPlayerLooper?
    @State var message: String?
    @State var qrGalerie = false
    @State var canalOuvert: EnvoiClient.Canal?
    @State var demandes: [EnvoiClient] = []
    @State var aConfirmer: EnvoiClient?
    @State var composeur: Composeur?
    @State var confirmerRetrait = false
    @State var retraitEnCours = false

    private var dossier: URL { Galerie.dossierEvenement(video) }
    private var nomEvenement: String { Galerie.nomEvenement(dossier) }
    private var liens: Galerie.Liens? { Galerie.liensPrevus(video) }
    private var enLigne: Bool { Galerie.estEnvoyee(video) }
    private var estImage: Bool { TypeSeance.estImage(video) }
    /// « photo », « GIF », « vidéo 360 »… pour les messages aux clients.
    private var quoi: String { TypeSeance.motPour(video) }
    /// Largeur / hauteur de la photo (verticale, horizontale ou bandelette).
    private var ratioImage: CGFloat {
        // Dimensions lues dans l'en-tête du fichier (sans charger toute la photo à chaque affichage).
        guard let s = CGImageSourceCreateWithURL(video as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let l = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat, h > 0 else { return 9.0 / 16.0 }
        let o = (p[kCGImagePropertyOrientation] as? Int) ?? 1
        return o >= 5 ? h / l : l / h
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if estImage {
                    VueImage(url: video)
                        .aspectRatio(ratioImage, contentMode: .fit)
                        .frame(maxHeight: 480)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else if let lecteur {
                    VideoPlayer(player: lecteur)
                        .aspectRatio(9.0 / 16.0, contentMode: .fit)
                        .frame(maxHeight: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if !avertissements.isEmpty {
                    DisclosureGroup("Remarques (\(avertissements.count))") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(avertissements, id: \.self) { a in
                                Text(a).font(.caption)
                            }
                        }
                    }
                    .font(.footnote)
                }

                if TypeSeance.de(video) == .photo {
                    CompteurVue(dossier: dossier, forfait: forfait).frame(maxWidth: .infinity, alignment: .leading)
                    Button { impression.imprimer(video) } label: {
                        Label("Imprimer", systemImage: "printer").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(impression.enCours)
                    EtatImpression()
                }
                Text("Envoyer au client").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                if Galerie.configuree, liens != nil {
                    blocQR
                    HStack(spacing: 10) {
                        ForEach(EnvoiClient.Canal.allCases) { c in
                            Button { canalOuvert = c } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: c.icone).font(.title2)
                                    Text(c.titre).font(.caption)
                                }
                                .frame(maxWidth: .infinity, minHeight: 58)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    demandesEnAttente
                } else {
                    Text("Galerie en ligne non réglée dans cette version : partage direct seulement.")
                        .font(.footnote).foregroundColor(.secondary)
                }

                HStack(spacing: 12) {
                    ShareLink(item: video) {
                        Label("AirDrop / Partager", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        enregistrerDansPhotos()
                    } label: {
                        Label("Photos", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
                if let message {
                    Text(message).font(.footnote)
                }
                HStack(spacing: 12) {
                    if let nouvellePrise {
                        Button(action: nouvellePrise) {
                            Text("Nouvelle prise").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    }
                    Button(action: terminer) {
                        Text("Terminer").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
                Button(role: .destructive) {
                    confirmerRetrait = true
                } label: {
                    Label(retraitEnCours ? "Suppression…" : "Supprimer de la galerie", systemImage: "trash")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .disabled(retraitEnCours)
                .confirmationDialog("Supprimer cette \(quoi) de la galerie ?", isPresented: $confirmerRetrait, titleVisibility: .visible) {
                    Button("Oui, supprimer", role: .destructive) {
                        retraitEnCours = true
                        Task {
                            do {
                                try await Galerie.retirer(video)
                                await MainActor.run { impression.retirer(video) }
                                await MainActor.run { retraitEnCours = false; terminer() }
                            } catch {
                                await MainActor.run { retraitEnCours = false; message = error.localizedDescription }
                            }
                        }
                    }
                    Button("Non", role: .cancel) {}
                } message: {
                    Text("Le client ne la verra plus dans la galerie. \(Marque.client ? "" : "Elle reste gardée dans le stockage de 360 FWI.")")
                }
            }
            .padding(.vertical, 4)
        }
        .onDisappear { Occupation.rendre() }
        .onAppear {
            Occupation.prendre()   // pas d'effacement automatique pendant qu'on regarde ou envoie la vidéo
            Mouchard.noteSiSeance("Résultat affiché")
            // Son de la vidéo même quand le bouton silencieux de l'iPhone est activé.
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            if !estImage {
                let joueur = AVQueuePlayer()
                boucle = AVPlayerLooper(player: joueur, templateItem: AVPlayerItem(url: video))
                lecteur = joueur
                joueur.play()
                Mouchard.noteSiSeance("Lecteur vidéo lancé")
            }
            recharger()
            forfait = (try? Data(contentsOf: dossier.appendingPathComponent("evenement.json"))).flatMap { try? JSONDecoder().decode(Evenement.self, from: $0) }?.forfaitPhotos
            envois.relancer()
            Mouchard.noteSiSeance("Résultat prêt")
        }
        .onDisappear {
            lecteur?.pause()
        }
        .sheet(item: $canalOuvert) { c in
            SaisieContact(canal: c) { contact in
                canalOuvert = nil
                let e = EnvoiClient(video: video.lastPathComponent, canal: c, contact: contact)
                EnvoisClients.ajouter(e, dossier)
                recharger()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { lancer(e) }
            }
        }
        .sheet(item: $composeur) { c in
            c.vue.ignoresSafeArea()
        }
        .alert("Le message est parti ?", isPresented: Binding(get: { aConfirmer != nil }, set: { if !$0 { aConfirmer = nil } })) {
            Button("Oui, envoyé") {
                if let e = aConfirmer { EnvoisClients.marquerFait(e.id, dossier) }
                aConfirmer = nil
                recharger()
            }
            Button("Pas encore", role: .cancel) { aConfirmer = nil }
        } message: {
            Text("Sans réseau, WhatsApp et Mail gardent le message et l'envoient tout seuls au retour du réseau : réponds « Oui » si tu as appuyé sur Envoyer.")
        }
    }

    // MARK: - QR code

    @ViewBuilder private var blocQR: some View {
        if let liens {
            VStack(spacing: 8) {
                Picker("", selection: $qrGalerie) {
                    Text(estImage ? (TypeSeance.de(video) == .gif ? "Son GIF" : "Sa photo") : "Sa vidéo").tag(false)
                    Text("Galerie").tag(true)
                }
                .pickerStyle(.segmented)
                if let image = Galerie.qr(qrGalerie ? liens.galerie : liens.video) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 210)
                        .padding(10)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                Text(qrGalerie ? "Toutes les photos et vidéos de l'événement, 30 jours." : (TypeSeance.de(video) == .gif ? "Scanne pour récupérer ton GIF (iPhone et Android)." : "Scanne pour récupérer ta \(quoi) (iPhone et Android)."))
                    .font(.footnote).foregroundColor(.secondary)
                if enLigne {
                    Label("En ligne", systemImage: "checkmark.circle.fill")
                        .font(.footnote).foregroundColor(.green)
                } else if envois.reseau {
                    Label("Envoi en cours…", systemImage: "arrow.up.circle")
                        .font(.footnote).foregroundColor(.secondary)
                } else {
                    Label("Pas de réseau : elle partira toute seule au retour du réseau. Le QR code marchera à ce moment-là.", systemImage: "wifi.slash")
                        .font(.footnote).foregroundColor(.orange)
                }
            }
        }
    }

    // MARK: - Envois aux clients

    @ViewBuilder private var demandesEnAttente: some View {
        let mienne = demandes.filter { $0.video == video.lastPathComponent }
        if !mienne.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(mienne) { e in
                    HStack {
                        Image(systemName: e.fait ? "checkmark.circle.fill" : "clock")
                            .foregroundColor(e.fait ? .green : .orange)
                        Text("\(e.canal.titre) · \(e.contact)").font(.footnote)
                        Spacer()
                        if !e.fait {
                            Button("Envoyer") { lancer(e) }.font(.footnote)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func recharger() {
        demandes = EnvoisClients.charger(dossier)
    }

    private func lancer(_ e: EnvoiClient) {
        guard let liens else { return }
        switch e.canal {
        case .whatsapp:
            var c = URLComponents(string: "https://wa.me/\(e.contact)")
            c?.queryItems = [URLQueryItem(name: "text", value: EnvoisClients.texteCourt(evenement: nomEvenement, liens: liens, quoi: quoi))]
            if let url = c?.url {
                ouvrirURL(url)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { aConfirmer = e }
            }
        case .sms:
            if MFMessageComposeViewController.canSendText() {
                composeur = Composeur(vue: AnyView(ComposeurSMS(numero: "+" + e.contact,
                    texte: EnvoisClients.texteCourt(evenement: nomEvenement, liens: liens, quoi: quoi)) { envoye in
                        composeur = nil
                        if envoye { EnvoisClients.marquerFait(e.id, dossier); recharger() }
                    }))
            } else {
                message = "Cet \(Appareil.nom) ne peut pas envoyer de SMS."
            }
        case .mail:
            let sujet = EnvoisClients.sujetMail(evenement: nomEvenement, quoi: quoi)
            let corps = EnvoisClients.corpsMail(evenement: nomEvenement, liens: liens, quoi: quoi)
            if MFMailComposeViewController.canSendMail() {
                composeur = Composeur(vue: AnyView(ComposeurMail(destinataire: e.contact, sujet: sujet, corps: corps) { envoye in
                    composeur = nil
                    if envoye { EnvoisClients.marquerFait(e.id, dossier); recharger() }
                }))
            } else {
                // Pas de compte dans l'app Mail : on ouvre l'app de mail par défaut (Gmail…) déjà remplie.
                var c = URLComponents()
                c.scheme = "mailto"
                c.path = e.contact
                c.queryItems = [URLQueryItem(name: "subject", value: sujet), URLQueryItem(name: "body", value: corps)]
                if let url = c.url {
                    ouvrirURL(url)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { aConfirmer = e }
                }
            }
        }
    }

    private func enregistrerDansPhotos() {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { statut in
            guard statut == .authorized || statut == .limited else {
                DispatchQueue.main.async { message = "Autorise l'accès : Réglages › \(Marque.app) › Photos." }
                return
            }
            let image = estImage
            PHPhotoLibrary.shared().performChanges({
                if image {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: video, options: nil)
                } else {
                    _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: video)
                }
            }) { ok, erreur in
                DispatchQueue.main.async {
                    message = ok ? "Enregistrée dans Photos." : "Échec : \(erreur?.localizedDescription ?? "erreur inconnue")"
                }
            }
        }
    }
}

struct Composeur: Identifiable {
    let id = UUID()
    let vue: AnyView
}

/// Saisie du numéro (WhatsApp, SMS) ou de l'adresse (Mail) du client.
struct SaisieContact: View {
    let canal: EnvoiClient.Canal
    let valider: (String) -> Void

    @Environment(\.dismiss) var fermer
    @AppStorage("indicatif") var indicatif = "+596"
    @State var saisie = ""
    @State var erreur: String?

    private let indicatifs = [("+596", "Martinique"), ("+590", "Guadeloupe"), ("+594", "Guyane"), ("+33", "France"), ("+1", "USA / Canada")]

    var body: some View {
        NavigationStack {
            Form {
                if canal == .mail {
                    TextField("adresse@exemple.com", text: $saisie)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    Picker("Indicatif", selection: $indicatif) {
                        ForEach(indicatifs, id: \.0) { i in Text("\(i.0) \(i.1)").tag(i.0) }
                    }
                    TextField("0696 12 34 56", text: $saisie)
                        .keyboardType(.phonePad)
                }
                if let erreur {
                    Text(erreur).foregroundColor(.red)
                }
                Section {
                    Text(canal == .mail
                         ? "Le mail part avec le lien de la vidéo et celui de la galerie."
                         : "Le message part avec le lien de la vidéo. Sans réseau, il partira au retour du réseau.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Envoi par \(canal.titre)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { fermer() } }
                ToolbarItem(placement: .confirmationAction) { Button("Envoyer", action: ok) }
            }
        }
    }

    private func ok() {
        if canal == .mail {
            let a = saisie.trimmingCharacters(in: .whitespaces)
            guard EnvoisClients.mailValide(a) else { erreur = "Adresse e-mail incomplète."; return }
            valider(a)
        } else {
            guard let n = EnvoisClients.numero(indicatif: indicatif, saisie: saisie) else { erreur = "Numéro incomplet."; return }
            valider(n)
        }
    }
}

struct ComposeurMail: UIViewControllerRepresentable {
    let destinataire: String
    let sujet: String
    let corps: String
    let fin: (Bool) -> Void

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.mailComposeDelegate = context.coordinator
        vc.setToRecipients([destinataire])
        vc.setSubject(sujet)
        vc.setMessageBody(corps, isHTML: false)
        return vc
    }

    func updateUIViewController(_ vc: MFMailComposeViewController, context: Context) {}
    func makeCoordinator() -> Coordinateur { Coordinateur(fin: fin) }

    final class Coordinateur: NSObject, MFMailComposeViewControllerDelegate {
        let fin: (Bool) -> Void
        init(fin: @escaping (Bool) -> Void) { self.fin = fin }
        func mailComposeController(_ c: MFMailComposeViewController, didFinishWith r: MFMailComposeResult, error: Error?) {
            fin(r == .sent)
        }
    }
}

struct ComposeurSMS: UIViewControllerRepresentable {
    let numero: String
    let texte: String
    let fin: (Bool) -> Void

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = context.coordinator
        vc.recipients = [numero]
        vc.body = texte
        return vc
    }

    func updateUIViewController(_ vc: MFMessageComposeViewController, context: Context) {}
    func makeCoordinator() -> Coordinateur { Coordinateur(fin: fin) }

    final class Coordinateur: NSObject, MFMessageComposeViewControllerDelegate {
        let fin: (Bool) -> Void
        init(fin: @escaping (Bool) -> Void) { self.fin = fin }
        func messageComposeViewController(_ c: MFMessageComposeViewController, didFinishWith r: MessageComposeResult) {
            fin(r == .sent)
        }
    }
}
