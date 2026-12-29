import AVFoundation
import PhotosUI
import SwiftUI

/// La règle des 2 appareils, dite clairement partout où l'on se connecte (décision de NicosS, 28/12/2026).
struct AvisAppareils: View {
    let nombre: Int
    var body: some View {
        Label("\(nombre) appareils au maximum. Avec un appareil de plus, tous sont bloqués, pas seulement le dernier.", systemImage: "lock.shield.fill")
            .font(.footnote).foregroundColor(.orange)
    }
}

/// Lit un QR code avec l'appareil photo, ou dans une image du téléphone.
struct LecteurQR: View {
    let lu: (String) -> Void
    @State private var image: PhotosPickerItem?
    @State private var camera = false
    @State private var erreur: String?

    private func recevoir(_ t: String?) {
        if let c = t.flatMap(Compte.codeQR) { erreur = nil; camera = false; lu(c) } else { erreur = "Ce n'est pas un QR code de connexion Mon Photobooth Perso." }
    }

    var body: some View {
        if camera {
            CameraQR { recevoir($0) }.frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 14)).listRowInsets(EdgeInsets())
        }
        Button {
            erreur = nil
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { if ok { camera.toggle() } else { erreur = "Autorise l'appareil photo dans Réglages, Mon Photobooth." } }
            }
        } label: { Label(camera ? "Arrêter la lecture" : "Lire avec l'appareil photo", systemImage: "qrcode.viewfinder") }
        PhotosPicker(selection: $image, matching: .images) { Label("Choisir l'image du QR code", systemImage: "photo") }
            .onChange(of: image) { i in
                guard let i else { return }
                Task {
                    let d = try? await i.loadTransferable(type: Data.self)
                    let c = d.flatMap { CIImage(data: $0) }
                    let q = c.flatMap { CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])?.features(in: $0).first as? CIQRCodeFeature }
                    await MainActor.run { image = nil; if let m = q?.messageString { recevoir(m) } else { erreur = "Aucun QR code trouvé dans cette image." } }
                }
            }
        if let erreur { Text(erreur).font(.footnote).foregroundColor(.red) }
    }
}

struct CameraQR: UIViewRepresentable {
    let lu: (String) -> Void

    final class Vue: UIView, AVCaptureMetadataOutputObjectsDelegate {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        let session = AVCaptureSession()
        var lu: ((String) -> Void)?
        private let file = DispatchQueue(label: "fwi360.qr")
        private var dernier = ""

        func demarrer() {
            let l = layer as! AVCaptureVideoPreviewLayer
            l.session = session; l.videoGravity = .resizeAspectFill
            let sortie = AVCaptureMetadataOutput()
            guard let d = AVCaptureDevice.default(for: .video), let e = try? AVCaptureDeviceInput(device: d), session.canAddInput(e), session.canAddOutput(sortie) else { return }
            session.addInput(e); session.addOutput(sortie)
            sortie.setMetadataObjectsDelegate(self, queue: .main)
            if sortie.availableMetadataObjectTypes.contains(.qr) { sortie.metadataObjectTypes = [.qr] }
            file.async { [session] in session.startRunning() }
        }
        func arreter() { file.async { [session] in session.stopRunning() } }
        func metadataOutput(_ o: AVCaptureMetadataOutput, didOutput l: [AVMetadataObject], from c: AVCaptureConnection) {
            guard let t = (l.first as? AVMetadataMachineReadableCodeObject)?.stringValue, t != dernier else { return }
            dernier = t; lu?(t)
        }
    }
    func makeUIView(context: Context) -> Vue { let v = Vue(); v.lu = lu; v.demarrer(); return v }
    func updateUIView(_ v: Vue, context: Context) { v.lu = lu }
    static func dismantleUIView(_ v: Vue, coordinator: ()) { v.arreter() }
}

/// Écrire à 360 FWI depuis l'app, ou par WhatsApp, téléphone et mail.
struct ContactView: View {
    @ObservedObject var compte = Compte.partage
    @State private var texte = ""
    @State private var envoi = false
    @State private var envoye = false
    @State private var erreur: String?
    @FocusState private var saisie: Bool

    var body: some View {
        Form {
            if compte.inscrit && !compte.deconnecte {
                Section {
                    TextField("Que s'est-il passé ?", text: $texte, axis: .vertical).lineLimit(4...10).focused($saisie)
                    Button {
                        envoi = true; erreur = nil; saisie = false
                        Task { erreur = await compte.ecrire(texte); envoi = false; if erreur == nil { envoye = true; texte = "" } }
                    } label: { HStack { if envoi { ProgressView() }; Text("Envoyer à 360 FWI").font(.headline) } }
                    .disabled(envoi || texte.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                    if envoye { Label("Message envoyé. 360 FWI te répond par mail ou par téléphone.", systemImage: "checkmark.circle.fill").foregroundColor(.green) }
                    if let erreur { Text(erreur).foregroundColor(.red) }
                } header: { Text("Écrire un message") } footer: { Text("Ta référence, le modèle de ton appareil et la version de l'app partent avec, pour t'aider plus vite.") }
            }
            Section("Nous joindre") {
                Link(destination: URL(string: "https://wa.me/596696968984")!) { Label("WhatsApp", systemImage: "message") }
                Link(destination: URL(string: "tel:+596696968984")!) { Label("Appeler le +596 696 96 89 84", systemImage: "phone") }
                Link(destination: URL(string: "mailto:360fwi972@gmail.com?subject=Mon%20Photobooth%20Perso")!) { Label("360fwi972@gmail.com", systemImage: "envelope") }
                Link(destination: URL(string: "https://360fwi972.com/")!) { Label("360fwi972.com", systemImage: "globe") }
            }
        }
        .navigationTitle("Contact et assistance").navigationBarTitleDisplayMode(.inline)
    }
}

/// Résultat d'une démo : la photo couverte de logos, son QR code valable 24 h, et le chemin vers la vraie version.
struct DemoView: View {
    let fichier: URL
    let recommencer: (() -> Void)?
    let fermer: () -> Void
    @State private var lien: String?
    @State private var durees = false
    @State private var cherche = true

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("C'était une démo").font(.title.bold())
                Group {
                    if fichier.pathExtension == "mp4" { LecteurDemo(url: fichier).aspectRatio(9 / 16, contentMode: .fit) }
                    else if let i = UIImage(contentsOfFile: fichier.path) { Image(uiImage: i).resizable().scaledToFit() }
                }
                .frame(maxHeight: 420).clipShape(RoundedRectangle(cornerRadius: 14))
                Text("La vraie photo est nette, sans logo, gardée dans la galerie de ton événement et prête à imprimer.").multilineTextAlignment(.center)
                if let lien, let q = Galerie.qr(lien) {
                    Image(uiImage: q).interpolation(.none).resizable().scaledToFit().frame(width: 150).padding(8).background(Color.white).cornerRadius(10)
                    Text("Scanne ce QR code comme un invité : la photo de démo reste en ligne 24 heures.").font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                } else if cherche { ProgressView("Je prépare ton QR code de démo…").font(.footnote) }
                Button { durees = true } label: { Text("Choisir une durée").font(.headline).frame(maxWidth: .infinity, minHeight: 50) }.buttonStyle(.borderedProminent)
                HStack {
                    if let recommencer { Button("Refaire une démo") { recommencer() }.buttonStyle(.bordered).disabled(Compte.partage.demos >= Compte.demosMax) }
                    Button("Terminer") { fermer() }.buttonStyle(.bordered)
                }
            }
            .padding().frame(maxWidth: 560)
        }
        .foregroundColor(.white)
        .task {
            Compte.partage.demoFaite()
            if let d = await FiligraneDemo.image(fichier) { lien = await Compte.partage.lienDemo(d) }
            cherche = false
        }
        .onDisappear { try? FileManager.default.removeItem(at: fichier) }
        .sheet(isPresented: $durees) { NavigationStack { PassesView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { durees = false } } } } }
    }
}

private struct LecteurDemo: UIViewRepresentable {
    let url: URL
    final class Vue: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var boucle: AVPlayerLooper?
    }
    func makeUIView(context: Context) -> Vue {
        let v = Vue(), p = AVQueuePlayer()
        v.boucle = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: url))
        (v.layer as! AVPlayerLayer).player = p; p.isMuted = true; p.play()
        return v
    }
    func updateUIView(_ v: Vue, context: Context) {}
}

/// Le logo 360 FWI : en-tête aux couleurs de l'app, et grande marque très claire derrière les listes.
struct EnTeteLogo: View {
    static let degrade = LinearGradient(colors: [Color(red: 1, green: 0.47, blue: 0.35), Color(red: 0.87, green: 0.19, blue: 0.58)], startPoint: .topLeading, endPoint: .bottomTrailing)
    var body: some View {
        HStack(spacing: 16) {
            Image("Logo360FWI").resizable().scaledToFit().padding(9).frame(width: 92, height: 92)
                .background(Circle().fill(Color.white)).shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .accessibilityLabel("Logo 360 FWI")
            VStack(alignment: .leading, spacing: 2) {
                Text("Mon Photobooth Perso").font(.system(.title2, design: .rounded).weight(.heavy)).minimumScaleFactor(0.7)
                Text("by 360 FWI").font(.system(.subheadline, design: .rounded).weight(.semibold)).opacity(0.9)
            }
            .foregroundColor(.white)
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(alignment: .trailing) {
            Image("Logo360FWI").renderingMode(.template).resizable().scaledToFit().foregroundColor(.white).opacity(0.13)
                .frame(width: 230).rotationEffect(.degrees(-14)).offset(x: 70, y: 18)
        }
        .background(Self.degrade).clipShape(RoundedRectangle(cornerRadius: 24))
    }
}

struct FondLogo: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background {
            ZStack(alignment: .bottomTrailing) {
                Color(.systemGroupedBackground)
                Image("Logo360FWI").renderingMode(.template).resizable().scaledToFit().foregroundColor(.primary).opacity(0.05)
                    .frame(width: 420).rotationEffect(.degrees(-14)).offset(x: 110, y: 60)
            }
            .ignoresSafeArea()
        }
    }
}
