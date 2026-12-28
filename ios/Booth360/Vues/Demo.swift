#if DEBUG
import SwiftUI

/// Écrans montrés dans le simulateur (variable ECRAN) pour relire la mise en page avant de donner l'app.
/// Absent de la version installée sur les téléphones.
struct DemoView: View {
    let ecran: String
    @State var photo: ReglagesPhoto = {
        var p = ReglagesPhoto()
        p.format = .bandelette3
        p.decor = DecorPhoto.modeles[2].decor
        p.decor.texte = "Léa & Marc"
        p.decor.sousTexte = "28 décembre 2026"
        return p
    }()

    private var evenement: EvenementLocal {
        var r = Evenement()
        r.nom = "Démo"
        r.types = ["photo"]
        r.formatPhoto = photo.format.rawValue
        r.decorPhoto = photo.decor
        r.choixInvites = ecran == "decors" ? ["decor"] : ecran == "filtre" ? ["filtre"] : ["format", "decor", "filtre"]
        return EvenementLocal(dossier: FileManager.default.temporaryDirectory.appendingPathComponent("demo"), reglages: r)
    }

    private var exemples: [UIImage] {
        (0..<2).compactMap { MontagePhoto.exemple($0, CGSize(width: 540, height: 450)).map { UIImage(cgImage: $0) } }
    }

    private var importee: URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("demo.jpg")
        if let c = MontagePhoto.exemple(0, CGSize(width: 1200, height: 1600)) { try? UIImage(cgImage: c).jpegData(compressionQuality: 0.9)?.write(to: u) }
        return u
    }

    var body: some View {
        switch ecran {
        case "essai":
            EssaiView()
        case "form":
            NavigationStack { Form { SectionsPhoto(photo: $photo, cadre: nil, cadrePropre: false, editeur: .constant(false)) }.navigationTitle("Nouvel événement") }
        case "editeur":
            EditeurDecorView(photo: $photo)
        case "fond":
            EditeurDecorView(photo: $photo).onAppear {
                if let d = try? Data(contentsOf: importee) { photo.fond = d; photo.decor.fond = .image; photo.decor.marge = true; photo.format = .bandelette2; photo.decor.photoL = 0.8; photo.decor.photoH = 0.55; photo.decor.photoE = 3; photo.decor.placer(.bas, .bandelette2)
                    if let i = MontagePhoto.imagePosee(d) { photo.decor.autocollants = [.init(emoji: "", x: 0.5, y: 0.16, taille: 0.5, image: i.base64)] } }
            }
        case "prise":
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 14) {
                    Spacer(minLength: 44)
                    VueDirecte(source: .iphone, cameraPhoto: CameraPhoto(), filtre: .original, proportion: 1.2, montree: exemples.first)
                    Spacer(minLength: 0)
                    BandePoses(poses: exemples, total: 3, proportion: 1.2)
                }
                .padding(12)
                Text("3").font(.system(size: 180, weight: .heavy, design: .rounded)).foregroundColor(.white).shadow(radius: 10)
            }
        case "feuilles":
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 12) {
                    ForEach(FormatPhoto.allCases) { f in
                        ApercuFeuille(style: StylePhoto(format: f, decor: DecorPhoto.modeles[FormatPhoto.allCases.firstIndex(of: f)! + 1].decor.avecTexte(de: photo.decor))).frame(height: 230)
                    }
                }.padding()
            }
        default:
            ZStack {
                Color.black.ignoresSafeArea()
                ChoixInvitesView(evenement: evenement, source: .photo, avant: true, cameraPhoto: CameraPhoto(), importee: importee) { _ in }
            }
            .preferredColorScheme(.dark)
        }
    }
}
#endif
