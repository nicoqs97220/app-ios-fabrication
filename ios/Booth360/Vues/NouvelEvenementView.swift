import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation

/// Création rapide d'un événement sur l'iPhone, modification (cadre, musique… en cours d'événement)
/// ou copie d'un événement existant avec tous ses réglages. Les réglages fins (segments, cadrage…)
/// se préparent sur le PC, avec les mêmes valeurs par défaut.
struct NouvelEvenementView: View {
    @Environment(\.dismiss) var fermer
    @EnvironmentObject var bibliotheque: Bibliotheque

    enum Choix { case cadre, musique }
    enum Mode { case nouveau, modifier(EvenementLocal), copie(EvenementLocal) }
    var mode: Mode = .nouveau
    @State var prerempli = false

    private var source: EvenementLocal? {
        switch mode {
        case .nouveau: return nil
        case .modifier(let e), .copie(let e): return e
        }
    }
    private var enModification: Bool { if case .modifier = mode { return true } else { return false } }

    @State var nom = ""
    @State var date = Date()
    @State var cadre: Data?
    @State var extensionCadre = "png"
    @State var nomCadre: String?
    @State var alerteCadre: String?
    @State var musique: URL?
    @State var nomMusique: String?
    @State var debutMusique = 0.0
    @State var dureeSon = 0.0

    private var dureeVideo: Double { PlanMontage.dureeFinale(source?.reglages.montage ?? ReglagesMontage(), dureePrise: dureeCapture) }
    /// Son choisi mais plus court que la vidéo finale. Demande de NicosS (14/12/2026) : on ne bloque pas,
    /// on prévient en rouge et on demande de choisir : changer de musique, ou garder ce son répété en boucle.
    private var sonTropCourt: Bool { musique != nil && dureeSon > 0 && dureeSon < dureeVideo - 0.05 }
    @State var boucleAcceptee = false
    /// Musique d'un événement déjà enregistré : son choix (boucle) a déjà été fait.
    @State var prerempliMusique = false
    private var choixBoucleManquant: Bool { sonTropCourt && !boucleAcceptee && types.contains(.video360) }
    @State var videoPourSon: PhotosPickerItem?
    @State var extractionSon = false
    @State var imageCadre: PhotosPickerItem?
    @State var chargementCadre = false
    @State var dureeCapture = 9.0
    @State var decompte = 5.0
    @State var annonce = true
    @State var erreur: String?
    @State var messageFinal: String?
    /// Types de séance cochés (décision de NicosS, 15/12/2026) et cadre propre à chacun.
    @State var types: Set<TypeSeance> = [Marque.typeDepart]
    @State var cadresTypes: [TypeSeance: Data] = [:]
    @State var photo = ReglagesPhoto()
    @State var editeurCadre = false
    private var typesOrdonnes: [TypeSeance] { TypeSeance.allCases.filter { types.contains($0) } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom (ex. Mariage Julie & Marc)", text: $nom)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                } header: {
                    Text("Événement")
                } footer: {
                    if enModification, let ref = source?.reglages.reference {
                        Text("Référence \(ref) : elle ne change pas, la galerie non plus. Les vidéos déjà faites gardent leur cadre et leur musique ; les suivantes prennent les nouveaux.")
                    } else if case .copie(let e) = mode {
                        Text("Copie de « \(e.reglages.nom) » avec tous ses réglages. Elle aura sa propre référence et sa propre galerie.")
                    }
                }
                sectionsTypes
                Section {
                    if let nomCadre {
                        Text(nomCadre).foregroundColor(.secondary)
                    }
                    PhotosPicker(selection: $imageCadre, matching: .images) {
                        HStack {
                            if chargementCadre { ProgressView() }
                            Text(cadre == nil ? "Choisir dans Photos…" : "Changer : choisir dans Photos…")
                        }
                    }
                    .disabled(chargementCadre)
                    Button(cadre == nil ? "Choisir dans Fichiers…" : "Changer : choisir dans Fichiers…") {
                        OuvrirFichiers.choisir(types: [.png, .image]) { charger($0, comme: .cadre) }
                    }
                    if cadre != nil {
                        Button("Retirer le cadre", role: .destructive) { cadre = nil; nomCadre = nil; alerteCadre = nil }
                    }
                    if let alerteCadre {
                        Text(alerteCadre).font(.footnote).foregroundColor(.orange)
                    }
                } header: {
                    Text(types.contains(.video360) ? "Cadre PNG (vidéo 360)" : "Cadre PNG principal")
                } footer: {
                    Text("1080 × 1920, centre transparent. Facultatif.")
                }
                if types.contains(.video360) {
                Section {
                    Button(nomMusique ?? "Choisir un son (Fichiers)…") {
                        OuvrirFichiers.choisir(types: [.audio, .mp3, .mpeg4Audio, .wav, .movie, .mpeg4Movie, .quickTimeMovie]) { charger($0, comme: .musique) }
                    }
                    PhotosPicker(selection: $videoPourSon, matching: .videos) {
                        HStack {
                            if extractionSon { ProgressView() }
                            Text("Reprendre le son d'une vidéo (Photos)…")
                        }
                    }
                    .disabled(extractionSon)
                    if musique != nil && !extractionSon {
                        Button("Retirer la musique", role: .destructive) { musique = nil; nomMusique = nil; dureeSon = 0 }
                    }
                    if let musique, !extractionSon {
                        SelecteurPassage(url: musique,
                                         dureeVoulue: dureeVideo,
                                         debut: $debutMusique,
                                         dureeSon: $dureeSon)
                    }
                    if sonTropCourt && !extractionSon {
                        if boucleAcceptee {
                            Label("Gardé : le son sera répété en boucle.", systemImage: "repeat")
                                .font(.footnote).foregroundColor(.red)
                        } else {
                            Button("Changer de musique") {
                                OuvrirFichiers.choisir(types: [.audio, .mp3, .mpeg4Audio, .wav, .movie, .mpeg4Movie, .quickTimeMovie]) { charger($0, comme: .musique) }
                            }
                            Button("Garder ce son (répété en boucle)") { boucleAcceptee = true }
                        }
                    }
                } header: {
                    Text("Musique")
                } footer: {
                    Text(String(format: "Il faut un son d'au moins %.0f s (la durée de la vidéo finale). Un son (MP3, M4A, WAV) ou une vidéo, par exemple une capture d'écran : l'app en reprend le son. Fais glisser la zone bleue sur le passage à garder. Sans musique, la vidéo est muette.", dureeVideo.rounded(.up)))
                }
                Section {
                    Stepper(String(format: "Durée de la prise : %g s", dureeCapture), value: $dureeCapture, in: 4...15, step: 1)
                } header: {
                    Text("Prise")
                } footer: {
                    Text("Montage : 3 s normal, 3 s ralenti ×4, la suite normal, puis tout à l'envers.")
                }
                }
                Section {
                    Picker("Temps avant la prise", selection: $decompte) {
                        ForEach(ReglagesCapture.decomptes, id: \.self) { Text(String(format: "%g s", $0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Afficher « Préparez-vous ! »", isOn: $annonce)
                } header: {
                    Text("Temps avant la prise")
                } footer: {
                    Text("Décompte affiché après « Lancer », pour laisser les invités se placer. « Préparez-vous ! » s'affiche 3 secondes avant, et demande à ceux qui ne sont pas sur la photo de s'écarter.")
                }
                SectionQuestions(questions: $photo.questions)
                if let erreur {
                    Text(erreur).foregroundColor(.red)
                }
            }
            .sheet(isPresented: $editeurCadre) { EditeurDecorView(photo: $photo, cadre: cadresTypes[.photo] ?? cadre) }
            .modifier(FondLogo())
            .navigationTitle(enModification ? "Modifier l'événement" : (source != nil ? "Copier l'événement" : "Nouvel événement"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { fermer() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(enModification ? "Enregistrer" : "Créer", action: creer)
                        .disabled(nom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || choixBoucleManquant || extractionSon)
                }
            }
            .onChange(of: videoPourSon) { videoChoisie($0) }
            .onAppear(perform: preremplir)
            .onChange(of: imageCadre) { imageChoisie($0) }
            .onChange(of: musique) { _ in if !prerempliMusique { boucleAcceptee = false }; prerempliMusique = false }
            .alert("Événement créé", isPresented: Binding(get: { messageFinal != nil }, set: { if !$0 { messageFinal = nil; fermer() } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(messageFinal ?? "")
            }
        }
    }

    /// Cases des types de séance et cadre propre à chaque type coché.
    @ViewBuilder private var sectionsTypes: some View {
        Section {
            ForEach(Marque.types) { t in
                Toggle(isOn: Binding(get: { types.contains(t) },
                                     set: { oui in if oui { types.insert(t) } else if types.count > 1 { types.remove(t) } })) {
                    Label(t.titre, systemImage: t.icone)
                }
            }
        } header: {
            Text("Types de séance")
        } footer: {
            Text("Coche un ou plusieurs types. Avec plusieurs types, tu choisis lequel au lancement.")
        }
        if types.contains(.photo) {
            SectionsPhoto(photo: $photo, cadre: cadresTypes[.photo] ?? cadre, cadrePropre: cadresTypes[.photo] != nil, editeur: $editeurCadre)
        }
        ForEach(typesOrdonnes.filter { $0 != .video360 }) { t in
            Section {
                LigneCadreType(type: t, donnees: Binding(get: { cadresTypes[t] }, set: { cadresTypes[t] = $0 }),
                               format: t == .photo ? photo.format : .ecran)
            } header: {
                Text(t == .photo ? "Ou ton cadre PNG pour les photos" : "Cadre \(t.titre)")
            } footer: {
                Text(t == .photo ? "Facultatif : un PNG transparent de \(photo.format.largeur) × \(photo.format.hauteur), posé par-dessus. Regarde le résultat dans l'aperçu ci-dessus."
                                 : "Facultatif : sans cadre à lui, ce type prend le cadre principal ci-dessous.")
            }
        }
    }

    private func charger(_ url: URL, comme choix: Choix) {
        erreur = nil
        switch choix {
        case .cadre:
            guard let data = try? Data(contentsOf: url) else {
                erreur = "Ce fichier n'est pas une image lisible."
                return
            }
            prendreCadre(data, nom: url.lastPathComponent)
        case .musique:
            // Le sélecteur a déjà copié le fichier dans l'app (asCopy).
            if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .movie) {
                reprendreSon(de: url, nom: url.lastPathComponent)
            } else {
                musique = url
                nomMusique = url.lastPathComponent
                debutMusique = 0
                dureeSon = 0
            }
        }
    }

    /// Cadre choisi dans Photos.
    private func imageChoisie(_ item: PhotosPickerItem?) {
        guard let item else { return }
        chargementCadre = true
        erreur = nil
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            await MainActor.run {
                chargementCadre = false
                imageCadre = nil
                if let data { prendreCadre(data, nom: "Image de Photos") } else { erreur = "Cette image n'a pas pu être lue." }
            }
        }
    }

    /// Garde le cadre en PNG (la transparence est conservée ; une photo HEIC ou JPEG est convertie).
    private func prendreCadre(_ data: Data, nom: String) {
        guard let image = UIImage(data: data) else {
            erreur = "Ce fichier n'est pas une image lisible."
            return
        }
        let estPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        guard let png = estPNG ? data : image.pngData() else {
            erreur = "Cette image n'a pas pu être convertie en PNG."
            return
        }
        cadre = png
        extensionCadre = "png"
        nomCadre = nom
        let l = image.size.width * image.scale
        let h = image.size.height * image.scale
        var alertes: [String] = []
        if abs(l / h - 1080.0 / 1920.0) > 0.01 {
            alertes.append("Le cadre fait \(Int(l))×\(Int(h)) : il sera étiré. Prépare-le en 1080×1920.")
        }
        if let alpha = image.cgImage?.alphaInfo,
           alpha == CGImageAlphaInfo.none || alpha == .noneSkipFirst || alpha == .noneSkipLast {
            alertes.append("Cette image n'a pas de transparence : elle couvrira toute la vidéo.")
        }
        alerteCadre = alertes.isEmpty ? nil : alertes.joined(separator: "\n")
    }

    /// Vidéo choisie dans Photos : on la copie, puis on en reprend le son.
    private func videoChoisie(_ item: PhotosPickerItem?) {
        guard let item else { return }
        extractionSon = true
        erreur = nil
        Task {
            do {
                guard let video = try await item.loadTransferable(type: VideoTransferable.self) else {
                    throw NSError(domain: "Booth360", code: 1, userInfo: [NSLocalizedDescriptionKey: "Vidéo illisible."])
                }
                await MainActor.run {
                    videoPourSon = nil
                    reprendreSon(de: video.url, nom: "vidéo de Photos")
                }
            } catch {
                await MainActor.run {
                    extractionSon = false
                    videoPourSon = nil
                    erreur = "Vidéo illisible : \(error.localizedDescription)"
                }
            }
        }
    }

    /// Extrait la piste son d'une vidéo en M4A (AVAssetExportSession, préréglage audio seul).
    private func reprendreSon(de video: URL, nom: String) {
        extractionSon = true
        erreur = nil
        let asset = AVURLAsset(url: video)
        let sortie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            extractionSon = false
            erreur = "Impossible de reprendre le son de cette vidéo."
            return
        }
        export.outputURL = sortie
        export.outputFileType = .m4a
        export.exportAsynchronously {
            let ok = export.status == .completed
            let message = export.error?.localizedDescription
            DispatchQueue.main.async {
                extractionSon = false
                if ok {
                    musique = sortie
                    debutMusique = 0
                    dureeSon = 0
                    nomMusique = "Son de la \(nom)"
                } else {
                    erreur = "Cette vidéo n'a pas de son utilisable" + (message.map { " (\($0))" } ?? ".")
                }
            }
        }
    }

    /// Modification ou copie : on part des réglages de l'événement choisi.
    private func preremplir() {
        guard !prerempli, let e = source else { return }
        prerempli = true
        let r = e.reglages
        nom = enModification ? r.nom : "\(r.nom) (copie)"
        date = enModification ? (r.dateEvenement ?? Date()) : Date()
        dureeCapture = min(15, max(4, r.capture.dureeS))
        decompte = ReglagesCapture.decomptes.min { abs($0 - r.capture.compteAReboursS) < abs($1 - r.capture.compteAReboursS) } ?? 5
        annonce = r.capture.annonce
        types = Set(r.typesSeance)
        photo = ReglagesPhoto(e)
        for (cle, nomFichier) in r.cadres ?? [:] {
            if let t = TypeSeance(rawValue: cle), let d = try? Data(contentsOf: e.dossier.appendingPathComponent(nomFichier)) {
                cadresTypes[t] = d
            }
        }
        if let u = e.urlCadre, let d = try? Data(contentsOf: u) {
            cadre = d
            extensionCadre = u.pathExtension.isEmpty ? "png" : u.pathExtension
            nomCadre = "Cadre actuel (toucher pour changer)"
        }
        if let u = e.urlMusique, FileManager.default.fileExists(atPath: u.path) {
            prerempliMusique = true
            boucleAcceptee = true
            musique = u
            nomMusique = "Musique actuelle (toucher pour changer)"
            debutMusique = r.musique?.debutS ?? 0
        }
    }

    private func creer() {
        if choixBoucleManquant {
            erreur = "Le son est plus court que la vidéo : touche « Changer de musique » ou « Garder ce son (répété en boucle) »."
            return
        }
        if case .modifier(let existant) = mode {
            do {
                _ = try bibliotheque.mettreAJour(existant, nom: nom, date: date, cadre: cadre, extensionCadre: extensionCadre,
                                                 musique: musique, debutMusique: debutMusique, dureeCapture: dureeCapture,
                                                 types: typesOrdonnes, cadresTypes: cadresTypes, photo: photo, decompte: decompte, annonce: annonce)
                if Evenement.formatDate.string(from: date) != existant.reglages.date {
                    if !Marque.client { ExpirationApp.programmerRappel(nom: nom, date: date) }
                }
                fermer()
            } catch {
                erreur = error.localizedDescription
            }
            return
        }
        do {
            let e = try bibliotheque.creer(nom: nom, date: date, cadre: cadre, extensionCadre: extensionCadre,
                                           musique: musique, debutMusique: debutMusique,
                                           dureeCapture: dureeCapture, types: typesOrdonnes, cadresTypes: cadresTypes,
                                           photo: photo, decompte: decompte, annonce: annonce,
                                           copieDe: source)
            if Marque.client { fermer(); return }
            ExpirationApp.programmerRappel(nom: e.reglages.nom, date: date)
            // Demande de NicosS : à chaque création d'événement, rappeler l'étape PC (iloader, 7 jours).
            messageFinal = ExpirationApp.messageCreation(pour: e.reglages.dateEvenement)
        } catch {
            erreur = error.localizedDescription
        }
    }
}

/// Cadre propre à un type de séance (photo, boomerang, GIF) : une ligne par bouton.
struct LigneCadreType: View {
    let type: TypeSeance
    @Binding var donnees: Data?
    var format: FormatPhoto = .ecran
    @State var image: PhotosPickerItem?
    @State var erreur: String?

    var body: some View {
        Group {
            Text(donnees == nil ? "Pas de cadre à lui : il prend le cadre principal." : "Cadre choisi (toucher en dessous pour changer).")
                .font(.footnote).foregroundColor(.secondary)
            PhotosPicker(selection: $image, matching: .images) {
                Text(donnees == nil ? "Choisir dans Photos…" : "Changer : choisir dans Photos…")
            }
            .onChange(of: image) { item in
                guard let item else { return }
                Task {
                    let d = try? await item.loadTransferable(type: Data.self)
                    await MainActor.run {
                        image = nil
                        if let d { prendre(d) } else { erreur = "Cette image n'a pas pu être lue." }
                    }
                }
            }
            Button(donnees == nil ? "Choisir dans Fichiers…" : "Changer : choisir dans Fichiers…") {
                OuvrirFichiers.choisir(types: [.png, .image]) { url in
                    if let d = try? Data(contentsOf: url) { prendre(d) } else { erreur = "Ce fichier n'est pas une image lisible." }
                }
            }
            if let a = MontagePhoto.alerteCadre(donnees, format: format) {
                Text(a).font(.footnote).foregroundColor(.orange)
            }
            if donnees != nil {
                Button("Retirer ce cadre", role: .destructive) { donnees = nil }
            }
            if let erreur {
                Text(erreur).font(.footnote).foregroundColor(.red)
            }
        }
    }

    /// Gardé en PNG (transparence conservée ; une photo HEIC ou JPEG est convertie).
    private func prendre(_ d: Data) {
        guard let img = UIImage(data: d) else { erreur = "Ce fichier n'est pas une image lisible."; return }
        let estPNG = d.starts(with: [0x89, 0x50, 0x4E, 0x47])
        guard let png = estPNG ? d : img.pngData() else { erreur = "Cette image n'a pas pu être convertie en PNG."; return }
        donnees = png
        erreur = nil
    }
}
