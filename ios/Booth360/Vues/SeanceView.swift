import SwiftUI

/// Plein écran pendant la séance : compte à rebours, enregistrement, transfert, montage, résultat.
struct SeanceView: View {
    @Environment(\.dismiss) var fermer
    @EnvironmentObject var ble: GoProBLE
    @EnvironmentObject var wifi: GoProWiFi

    let evenement: EvenementLocal
    var type: TypeSeance = .video360
    let source: SourcePrise
    var avant = false
    let videoImportee: URL?
    /// Essai sans durée en cours : petite photo pleine de logos, rien n'est gardé.
    var demo = false

    @StateObject var seance = Seance()
    @StateObject var camera = CameraIPhone()
    @StateObject var cameraPhoto = CameraPhoto()
    @State var essai = 0
    /// Format, décor et filtre choisis par les invités (nil : pas encore choisi).
    @State var style: StylePhoto?

    /// Fichier dont le questionnaire est rempli ou passé.
    @State var repondu: URL?
    private var questions: [Question] { (evenement.reglages.questions ?? []).filter(\.valable) }
    private var choixDemande: Bool { type == .photo && !evenement.reglages.choixDesInvites.isEmpty }
    private var styleActuel: StylePhoto { style ?? evenement.stylePhoto }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if choixDemande && style == nil {
                ChoixInvitesView(evenement: evenement, source: source, avant: avant, cameraPhoto: cameraPhoto, importee: videoImportee) { style = $0 }
            } else {
                if type == .photo && seance.apercuVisible && (source == .iphone || source == .dslr) {
                    prisePhoto
                } else if source == .iphone && seance.apercuVisible {
                    ApercuCamera(session: camera.session).ignoresSafeArea()
                }
                contenu
                    .padding()
            }
            if seance.etape == .declenchement {
                Color.white.ignoresSafeArea()   // éclair au moment de la photo
            }
        }
        .overlay(alignment: .topLeading) {
            if seance.etape != .termine {
                Button {
                    fermer()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .foregroundColor(.white.opacity(0.7))
                }
                .padding()
            }
        }
        .preferredColorScheme(.dark)
        .task(id: Lancement(essai: essai, pret: !choixDemande || style != nil)) {
            guard !choixDemande || style != nil else { return }
            await seance.executer(evenement: evenement, type: type, source: source, avant: avant, ble: ble, wifi: wifi,
                                  camera: camera, cameraPhoto: cameraPhoto, videoImportee: videoImportee, style: type == .photo ? styleActuel : nil, demo: demo)
        }
        .onDisappear {
            Mouchard.seanceFinie()
            camera.arreter()
            cameraPhoto.arreter()
            if source == .dslr { Task { await AppareilPhotoUSB.partage.arreterApercu() } }
        }
    }

    private struct Lancement: Equatable {
        let essai: Int
        let pret: Bool
    }

    /// Prise photo : l'aperçu a exactement la forme de la photo, et les photos déjà prises sont en dessous.
    private var prisePhoto: some View {
        let st = styleActuel
        let zones = st.format.emplacements(st.decor)
        let z = zones[min(seance.poses.count, zones.count - 1)]
        return VStack(spacing: 14) {
            Spacer(minLength: 44)
            VueDirecte(source: source, cameraPhoto: cameraPhoto, filtre: st.filtre, proportion: z.width / z.height, montree: seance.montree)
            Spacer(minLength: 0)
            if zones.count > 1 {
                BandePoses(poses: seance.poses, total: zones.count, proportion: z.width / z.height)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var contenu: some View {
        switch seance.etape {
        case .preparation(let texte):
            VStack(spacing: 16) {
                ProgressView().tint(.white)
                Text(texte).font(.title3).foregroundColor(.white).shadow(radius: 6)
            }
        case .annonce:
            VStack(spacing: 14) {
                Text("Préparez-vous !").font(.system(size: 54, weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                Text("Si vous n'êtes pas sur la photo, écartez-vous.").font(.title2.bold())
            }
            .multilineTextAlignment(.center).foregroundColor(.white).shadow(radius: 8)
            .padding(24).background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 28)).padding(20)
        case .compte(let n):
            VStack(spacing: 8) {
                if let pose = seance.poseTexte {
                    Text(pose).font(.title.bold()).foregroundColor(.white).shadow(radius: 6)
                }
                Text("\(n)")
                    .font(.system(size: 180, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(radius: 10)
            }
        case .entrePoses(let reste, let prochaine, let total):
            VStack(spacing: 14) {
                Text("Photo \(prochaine) sur \(total) dans")
                    .font(.title.bold()).foregroundColor(.white).shadow(radius: 6)
                Text("\(reste)")
                    .font(.system(size: 160, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(radius: 10)
                Button {
                    seance.passerAttente = true
                } label: {
                    Text("Photo suivante maintenant")
                        .font(.title3.bold())
                        .frame(minWidth: 260, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
            }
        case .enregistrement(let reste):
            VStack(spacing: 8) {
                Label("Enregistrement", systemImage: "record.circle")
                    .font(.title2.bold())
                    .foregroundColor(.red)
                Text("\(reste)")
                    .font(.system(size: 120, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(radius: 10)
            }
        case .declenchement:
            EmptyView()
        case .transfert:
            VStack(spacing: 16) {
                ProgressView().tint(.white)
                Text("Je récupère la vidéo de la GoPro…").font(.title3)
            }
        case .montage(let p):
            VStack(spacing: 16) {
                ProgressView(value: p)
                    .tint(.white)
                    .frame(width: 260)
                Text(type == .photo ? "Préparation de la photo…" : "Montage… \(Int(p * 100)) %").font(.title3)
            }
        case .termine:
            if let r = seance.resultat, demo {
                Marque.ecranDemo(r.video, source == .photo ? nil : { style = nil; essai += 1 }) { fermer() }
            } else if let r = seance.resultat, !questions.isEmpty, repondu != r.video {
                QuestionnaireView(questions: questions, fichier: r.video.lastPathComponent, dossier: evenement.dossier) { repondu = r.video }
            } else if let r = seance.resultat {
                ResultatView(video: r.video,
                             avertissements: r.avertissements,
                             nouvellePrise: source == .photo ? nil : { style = nil; essai += 1 },
                             terminer: { fermer() })
            }
        case .erreur(let message):
            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 48))
                    .foregroundColor(.yellow)
                Text(message)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    if source != .photo {
                        Button("Réessayer") { essai += 1 }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Fermer") { fermer() }
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}
