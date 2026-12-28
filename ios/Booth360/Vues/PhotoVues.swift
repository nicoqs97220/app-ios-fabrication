import PhotosUI
import SwiftUI
import UIKit

/// La feuille telle que le client la recevra, avec des invités dessinés (ou la photo donnée).
struct ApercuFeuille: View {
    let style: StylePhoto
    var cadre: Data?
    var fond: Data?
    var photo: URL?
    var sansAutocollants = false
    @State var image: UIImage?

    private struct Cle: Equatable {
        let style: StylePhoto
        let cadre: Int?
        let fond: Int?
        let photo: URL?
        let sans: Bool
    }

    var body: some View {
        ZStack {
            Color(white: 0.9)
            if let image { Image(uiImage: image).resizable() }
        }
        .aspectRatio(CGFloat(style.format.largeur) / CGFloat(style.format.hauteur), contentMode: .fit)
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
        .task(id: Cle(style: style, cadre: cadre?.hashValue, fond: fond?.hashValue, photo: photo, sans: sansAutocollants)) {
            let (st, c, f, p, sans) = (style, cadre, fond, photo, sansAutocollants)
            let i = await Task.detached(priority: .userInitiated) { () -> UIImage in
                let d = p.flatMap { try? Data(contentsOf: $0) }
                return MontagePhoto.feuille(style: st, donneesCadre: c, donneesFond: f,
                                            echelle: 900 / CGFloat(max(st.format.largeur, st.format.hauteur)), sansAutocollants: sans) { n, t in
                    (d.flatMap { MontagePhoto.lire($0, pour: t) } ?? MontagePhoto.exemple(n, t, retouche: st.retouche)).map { st.filtre.appliquer($0) }
                }
            }.value
            if !Task.isCancelled { image = i }
        }
    }
}

/// Dessin d'un format : la feuille et ses photos numérotées.
struct CarteFormat: View {
    let format: FormatPhoto
    var choisi = false

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                let e = min(g.size.width / CGFloat(format.largeur), g.size.height / CGFloat(format.hauteur))
                let l = CGFloat(format.largeur) * e, h = CGFloat(format.hauteur) * e
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white)
                    ForEach(Array(format.emplacements(.pleineFeuille).enumerated()), id: \.offset) { i, z in
                        ZStack {
                            Rectangle().fill(Color(red: 0.55, green: 0.66, blue: 0.75))
                            Text("\(i + 1)").font(.caption2.bold()).foregroundColor(.white)
                        }
                        .frame(width: z.width * e, height: z.height * e)
                        .offset(x: z.minX * e, y: z.minY * e)
                    }
                }
                .frame(width: l, height: h)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.gray.opacity(0.5)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: 84, height: 104)
            Text(format.titreCourt).font(.caption.bold()).multilineTextAlignment(.center).lineLimit(1).minimumScaleFactor(0.8)
            Text(format.poses > 1 ? "\(format.poses) photos" : "1 photo").font(.caption2).foregroundColor(.secondary)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(choisi ? Color.accentColor.opacity(0.16) : Color.gray.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(choisi ? Color.accentColor : .clear, lineWidth: 2.5))
    }
}

/// Pastilles des filtres, chacune montrée sur un exemple.
struct BandeFiltres: View {
    @Binding var filtre: FiltrePhoto

    private static let exemples: [FiltrePhoto: UIImage] = {
        var r: [FiltrePhoto: UIImage] = [:]
        guard let c = MontagePhoto.exemple(1, CGSize(width: 150, height: 150)) else { return r }
        for f in FiltrePhoto.allCases { r[f] = UIImage(cgImage: f.appliquer(c)) }
        return r
    }()

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(Marque.reglages.filtres ? FiltrePhoto.allCases : [.original]) { f in
                    Button { filtre = f } label: {
                        VStack(spacing: 4) {
                            if let i = Self.exemples[f] {
                                Image(uiImage: i).resizable().scaledToFill().frame(width: 58, height: 58).clipShape(Circle())
                                    .overlay(Circle().stroke(filtre == f ? Color.accentColor : Color.gray.opacity(0.4), lineWidth: filtre == f ? 3 : 1))
                            }
                            Text(f.titre).font(.caption2).fontWeight(filtre == f ? .bold : .regular)
                        }
                        .foregroundColor(.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
        }
    }
}

/// Réglages photo dans le formulaire de l'événement : aperçu, format dessiné, cadre, filtre, choix des invités.
struct SectionsPhoto: View {
    @Binding var photo: ReglagesPhoto
    var cadre: Data?
    var cadrePropre: Bool
    /// La fenêtre du cadre est tenue par le formulaire : attachée ici, à une section, elle se refermait toute seule.
    @Binding var editeur: Bool
    @State var imageDerriere: PhotosPickerItem?

    var style: StylePhoto { StylePhoto(format: photo.format, decor: photo.decor, filtre: photo.filtre, retouche: photo.retouche) }

    var body: some View {
        Section {
            ApercuFeuille(style: style, cadre: cadre, fond: photo.fond)
                .frame(maxWidth: .infinity)
                .frame(height: 330)
                .padding(.vertical, 6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(FormatPhoto.allCases) { f in
                        Button { if f != photo.format { photo.decor.photoPos = [] }; photo.format = f } label: { CarteFormat(format: f, choisi: photo.format == f) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Button { editeur = true } label: {
                Label("Choisir ou créer le cadre", systemImage: "paintpalette").font(.headline)
            }
            if !cadrePropre, let a = MontagePhoto.alerteCadre(cadre, format: photo.format) {
                Text("Cadre principal : " + a).font(.footnote).foregroundColor(.orange)
            }
        } header: {
            Text("Photo : ce que le client recevra")
        } footer: {
            Text(photo.format.titre + (photo.format.poses > 1 ? " : \(photo.format.poses) photos à la suite, \(FormatPhoto.entrePoses) s entre chaque." : ". Glisse les formats pour voir les autres."))
        }
        Section {
            Picker("Derrière les invités", selection: $photo.retouche.fond) {
                ForEach(RetouchePhoto.Fond.allCases) { Text($0.titre).tag($0) }
            }
            if photo.retouche.fond == .couleur {
                ColorPicker("Couleur du fond", selection: Binding(get: { Color(UIColor(hexa: photo.retouche.couleur)) },
                                                                 set: { photo.retouche.couleur = UIColor($0).hexa }), supportsOpacity: false)
            }
            if photo.retouche.fond == .image {
                PhotosPicker(selection: $imageDerriere, matching: .images) {
                    Label(photo.retouche.donnees == nil ? "Choisir l'image de fond" : "Changer l'image de fond", systemImage: "photo")
                }
                .onChange(of: imageDerriere) { item in
                    guard let item else { return }
                    Task {
                        let d = (try? await item.loadTransferable(type: Data.self)).flatMap { MontagePhoto.reduire($0) }
                        await MainActor.run { imageDerriere = nil; if let d { photo.retouche.donnees = d } }
                    }
                }
                if photo.retouche.donnees == nil { Text("Sans image choisie, les photos gardent leur vrai décor.").font(.footnote).foregroundColor(.orange) }
            }
            Picker("Filtre beauté", selection: $photo.retouche.beaute) {
                ForEach(0..<4, id: \.self) { Text(RetouchePhoto.niveaux[$0]).tag($0) }
            }
        } header: {
            Text("Retrait du fond et filtre beauté")
        } footer: {
            Text("L'app découpe les invités et remplace ce qu'il y a derrière eux, sans fond vert. Le filtre beauté lisse la peau des visages sans l'éclaircir. Avec l'\(Appareil.nom), l'effet se voit en direct\(Marque.client ? "." : " ; avec le Canon, sur la photo prise.")")
        }
        Section {
            HStack {
                Text("Nombre de photos vendues")
                Spacer()
                TextField("aucun", text: Binding(get: { photo.forfait > 0 ? String(photo.forfait) : "" },
                                                 set: { photo.forfait = min(9999, Int($0.filter(\.isNumber)) ?? 0) }))
                    .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90)
                    .accessibilityIdentifier("forfait")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach([100, 200, 400, 500, 600], id: \.self) { n in
                        Button("\(n)") { photo.forfait = n }.buttonStyle(.bordered).tint(photo.forfait == n ? .accentColor : .gray)
                    }
                }
            }
        } header: {
            Text("Compteur de photos")
        } footer: {
            Text("L'administrateur et les hôtesses voient combien il en reste pendant l'événement. Vide : pas de compteur.")
        }
        Section("Filtre des photos") {
            BandeFiltres(filtre: $photo.filtre)
        }
        Section {
            ForEach(ChoixInvite.allCases) { c in
                Toggle(c.titre, isOn: Binding(get: { photo.choix.contains(c) },
                                              set: { oui in if oui { photo.choix.insert(c) } else { photo.choix.remove(c) } }))
            }
            if photo.choix.contains(.format) {
                DisclosureGroup("Formats proposés (\(photo.formats.count))") {
                    ForEach(FormatPhoto.allCases) { f in
                        Toggle(f.titre, isOn: Binding(get: { photo.formats.contains(f) },
                                                      set: { oui in if oui { photo.formats.insert(f) } else if photo.formats.count > 1 { photo.formats.remove(f) } }))
                    }
                }
            }
        } header: {
            Text("Les invités choisissent eux-mêmes")
        } footer: {
            Text("Rien de coché : les invités passent directement à la photo, avec tes réglages.")
        }
    }
}

/// Création du cadre : modèles prêts ou grande photo, puis fond, forme, texte et autocollants.
struct EditeurDecorView: View {
    @Environment(\.dismiss) var fermer
    @Binding var photo: ReglagesPhoto
    var cadre: Data?
    @State var choisi: UUID?
    @State var image: PhotosPickerItem?
    @State var logo: PhotosPickerItem?
    @State var ensemble = false
    /// Coin de la photo (ou centre du texte) au début du geste, en pixels de la feuille.
    @State var depart: CGPoint?
    @State var tenue: Int?
    @State var erreur: String?

    static let emojis = ["❤️", "💍", "🥂", "🎉", "🎈", "🎂", "⭐️", "✨", "🌴", "🌺", "🍍", "🌸", "🦋", "👑", "💃🏾", "🕺🏾", "🎶", "📸", "🎄", "❄️", "🎁", "👶🏾", "🎓", "🔥"]

    private var style: StylePhoto { StylePhoto(format: photo.format, decor: photo.decor, filtre: photo.filtre, retouche: photo.retouche) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                apercu
                    .frame(maxWidth: .infinity)
                    .frame(height: 340)
                    .padding(.vertical, 10)
                    .background(Color.gray.opacity(0.18))
                Form {
                    sectionChoix
                    if photo.decor.fond == .image { sectionImage } else { sectionFond }
                    sectionTaille
                    sectionTexte
                    sectionLogo
                    sectionAutocollants
                }
            }
            .navigationTitle("Cadre des photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Terminé") { fermer() } }
            }
        }
        .onChange(of: image) { item in
            guard let item else { return }
            Task {
                let d = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    image = nil
                    prendreFond(d)
                }
            }
        }
        .onChange(of: logo) { item in
            guard let item else { return }
            Task {
                let d = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    logo = nil
                    poser(d)
                }
            }
        }
    }

    /// Aperçu exact ; photos, texte, images et autocollants se déplacent au doigt.
    private var apercu: some View {
        ApercuFeuille(style: style, cadre: cadre, fond: photo.fond, sansAutocollants: true)
            .overlay {
                GeometryReader { g in
                    prisesPhotos(g.size)
                    priseTexte(g.size)
                    ForEach($photo.decor.autocollants) { $a in
                        dessin(a, g.size.width)
                            .padding(2)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(choisi == a.id ? Color.accentColor : .clear, lineWidth: 2))
                            .rotationEffect(.degrees(a.angle))
                            .position(x: g.size.width * a.x, y: g.size.height * a.y)
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("feuille"))
                                .onChanged { v in
                                    choisi = a.id
                                    a.x = min(1, max(0, v.location.x / g.size.width))
                                    a.y = min(1, max(0, v.location.y / g.size.height))
                                })
                    }
                }
                .coordinateSpace(name: "feuille")
            }
    }

    @ViewBuilder private func dessin(_ a: DecorPhoto.Autocollant, _ largeur: CGFloat) -> some View {
        if let i = a.uiImage {
            Image(uiImage: i).resizable().frame(width: largeur * a.taille, height: largeur * a.taille * i.size.height / i.size.width)
        } else {
            Text(a.emoji).font(.system(size: largeur * a.taille)).fixedSize()
        }
    }

    /// Une zone à attraper sur chaque photo.
    @ViewBuilder private func prisesPhotos(_ t: CGSize) -> some View {
        let f = photo.format, e = t.width / CGFloat(f.largeur)
        if f.poses > 1 || photo.decor.marge {
            ForEach(Array(f.emplacements(photo.decor).enumerated()), id: \.offset) { i, z in
                let groupe = ensemble || f.poses == 1
                Rectangle()
                    .stroke(tenue != nil && (groupe || tenue == i) ? Color.accentColor : .clear, lineWidth: 2)
                    .contentShape(Rectangle())
                    .frame(width: z.width * e, height: z.height * e)
                    .position(x: z.midX * e, y: z.midY * e)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("feuille"))
                        .onChanged { v in
                            if depart == nil {
                                choisi = nil
                                tenue = i
                                depart = f.emplacements(groupe ? photo.decor.pourAutreFormat : photo.decor)[groupe ? 0 : i].origin
                            }
                            guard let d = depart else { return }
                            photo.decor.deplacer(groupe ? nil : i, vers: CGPoint(x: d.x + v.translation.width / e, y: d.y + v.translation.height / e), f)
                        }
                        .onEnded { _ in depart = nil; tenue = nil })
            }
        }
    }

    @ViewBuilder private func priseTexte(_ t: CGSize) -> some View {
        let f = photo.format, L = CGFloat(f.largeur), H = CGFloat(f.hauteur), e = t.width / L
        if !(photo.decor.texte + photo.decor.sousTexte).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let b = f.bandeTexte(surPhoto: f.poses == 1 && !photo.decor.marge)
            Color.clear
                .contentShape(Rectangle())
                .frame(width: L * 0.7 * e, height: b.height * 0.55 * e)
                .position(x: (L / 2 + CGFloat(photo.decor.texteX) * L) * e, y: (b.midY + CGFloat(photo.decor.texteY) * H) * e)
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("feuille"))
                    .onChanged { v in
                        if depart == nil { depart = CGPoint(x: photo.decor.texteX, y: photo.decor.texteY) }
                        guard let d = depart else { return }
                        let x = Double(d.x + v.translation.width / t.width), y = b.midY / H + d.y + v.translation.height / t.height
                        photo.decor.texteX = abs(x) < 0.02 ? 0 : min(0.45, max(-0.45, x))
                        photo.decor.texteY = Double(min(0.96, max(0.04, y)) - b.midY / H)
                    }
                    .onEnded { _ in depart = nil })
        }
    }

    private var sectionChoix: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(DecorPhoto.modeles) { m in
                        Button { photo.decor = m.decor.avecTexte(de: photo.decor); choisi = nil } label: {
                            VStack(spacing: 4) {
                                ApercuFeuille(style: StylePhoto(format: photo.format, decor: m.decor)).frame(height: 120)
                                Text(m.nom).font(.caption2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
            PhotosPicker(selection: $image, matching: .images) {
                Label("Mettre ma photo derrière (Photos)…", systemImage: "photo")
            }
            Button {
                OuvrirFichiers.choisir(types: [.image]) { prendreFond(try? Data(contentsOf: $0)) }
            } label: {
                Label("Mettre ma photo derrière (Fichiers)…", systemImage: "folder")
            }
            if let erreur { Text(erreur).font(.footnote).foregroundColor(.red) }
        } header: {
            Text("Cadres prêts, ou ta photo")
        }
    }

    private var sectionImage: some View {
        Section("Ma photo") {
            reglette("Taille", $photo.decor.imageZoom, 1...3)
            reglette("Gauche / droite", $photo.decor.imageX, 0...1)
            reglette("Haut / bas", $photo.decor.imageY, 0...1)
            reglette("Éclaircir", $photo.decor.imageVoile, 0...0.8)
            formes
        }
    }

    private var sectionFond: some View {
        Section("Fond et forme") {
            Picker("Motif", selection: $photo.decor.fond) {
                ForEach(DecorPhoto.Fond.allCases.filter { $0 != .image }) { Text($0.titre).tag($0) }
            }
            ColorPicker("Couleur du fond", selection: couleur(\.couleur1), supportsOpacity: false)
            if photo.decor.fond != .uni {
                ColorPicker("Couleur du motif", selection: couleur(\.couleur2), supportsOpacity: false)
            }
            formes
        }
    }

    @ViewBuilder private var formes: some View {
        if photo.format.poses == 1 {
            Toggle("Décor visible autour de la photo", isOn: $photo.decor.marge)
        }
        Picker("Forme des photos", selection: $photo.decor.forme) {
            ForEach(DecorPhoto.Forme.allCases) { Text($0.titre).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// Taille et place des photos sur la feuille.
    private var sectionTaille: some View {
        Section {
            reglette("Largeur", taille(\.photoL), 0.3...1)
            reglette("Hauteur", taille(\.photoH), 0.3...1)
            if photo.format.poses > 1 {
                reglette("Espacement", taille(\.photoE), 0...photo.format.ecartMax)
            }
            HStack {
                Button("En haut") { photo.decor.placer(.haut, photo.format) }
                Spacer()
                Button("Au milieu") { photo.decor.placer(.milieu, photo.format) }
                Spacer()
                Button("En bas") { photo.decor.placer(.bas, photo.format) }
            }
            .buttonStyle(.bordered)
            if photo.format.poses > 1 {
                Toggle("Déplacer toutes les photos ensemble", isOn: $ensemble)
            }
            Button("Tout remettre comme au départ") { photo.decor.placesDe(DecorPhoto()) }
        } header: {
            Text("Taille et place des photos")
        } footer: {
            Text("Sur l'aperçu, fais glisser une photo ou le texte au doigt.")
        }
    }

    private func taille(_ c: WritableKeyPath<DecorPhoto, Double>) -> Binding<Double> {
        Binding(get: { photo.decor[keyPath: c] },
                set: { photo.decor[keyPath: c] = $0; photo.decor.marge = true })
    }

    private var sectionTexte: some View {
        Section("Texte") {
            TextField("Noms (ex. Léa & Marc)", text: $photo.decor.texte)
            TextField("Date ou message", text: $photo.decor.sousTexte)
            Picker("Écriture", selection: $photo.decor.police) {
                ForEach(DecorPhoto.Police.allCases) { Text($0.titre).tag($0) }
            }
            ColorPicker("Couleur du texte", selection: couleur(\.couleurTexte), supportsOpacity: false)
        }
    }

    private var sectionLogo: some View {
        Section {
            PhotosPicker(selection: $logo, matching: .images) {
                Label("Ajouter une image (Photos)…", systemImage: "photo.badge.plus")
            }
            Button {
                OuvrirFichiers.choisir(types: [.image]) { poser(try? Data(contentsOf: $0)) }
            } label: {
                Label("Ajouter une image (Fichiers)…", systemImage: "folder.badge.plus")
            }
            if let i = photo.decor.autocollants.firstIndex(where: { $0.id == choisi }), photo.decor.autocollants[i].image != nil { reglagesChoisi(i) }
        } header: {
            Text("Mon image ou mon logo, posé sur le cadre")
        }
    }

    @ViewBuilder private func reglagesChoisi(_ i: Int) -> some View {
        let image = photo.decor.autocollants[i].image != nil
        reglette("Taille", Binding(get: { photo.decor.autocollants.indices.contains(i) ? photo.decor.autocollants[i].taille : 0.2 },
                                   set: { if photo.decor.autocollants.indices.contains(i) { photo.decor.autocollants[i].taille = $0 } }), 0.06...(image ? 1 : 0.6))
        reglette("Tourner", Binding(get: { photo.decor.autocollants.indices.contains(i) ? photo.decor.autocollants[i].angle : 0 },
                                    set: { if photo.decor.autocollants.indices.contains(i) { photo.decor.autocollants[i].angle = $0 } }), -180...180)
        Button(image ? "Retirer cette image" : "Retirer cet autocollant", role: .destructive) {
            photo.decor.autocollants.removeAll { $0.id == choisi }
            choisi = nil
        }
    }

    private func poser(_ d: Data?) {
        guard let d, let i = MontagePhoto.imagePosee(d) else { erreur = "Cette image n'a pas pu être lue."; return }
        erreur = nil
        let L = Double(photo.format.largeur), H = Double(photo.format.hauteur), r = Double(i.taille.height / i.taille.width)
        let t = min(0.6, 0.28 * H / L / r)
        let a = DecorPhoto.Autocollant(emoji: "", x: 0.5, y: min(0.5, t / 2 * r * L / H + 0.02), taille: t, image: i.base64)
        photo.decor.autocollants.append(a)
        choisi = a.id
    }

    private var sectionAutocollants: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 8) {
                ForEach(Self.emojis, id: \.self) { e in
                    Button {
                        let a = DecorPhoto.Autocollant(emoji: e, x: 0.5, y: 0.5, taille: 0.2)
                        photo.decor.autocollants.append(a)
                        choisi = a.id
                    } label: { Text(e).font(.system(size: 30)) }
                    .buttonStyle(.plain)
                }
            }
            if let i = photo.decor.autocollants.firstIndex(where: { $0.id == choisi }), photo.decor.autocollants[i].image == nil { reglagesChoisi(i) }
        } header: {
            Text("Autocollants")
        } footer: {
            Text("Touche un autocollant pour l'ajouter, puis déplace-le au doigt sur l'aperçu.")
        }
    }

    private func reglette(_ titre: String, _ v: Binding<Double>, _ plage: ClosedRange<Double>) -> some View {
        HStack {
            Text(titre).frame(width: 130, alignment: .leading)
            Slider(value: v, in: plage)
        }
    }

    private func couleur(_ c: WritableKeyPath<DecorPhoto, String>) -> Binding<Color> {
        Binding(get: { Color(UIColor(hexa: photo.decor[keyPath: c])) },
                set: { photo.decor[keyPath: c] = UIColor($0).hexa })
    }

    private func prendreFond(_ d: Data?) {
        guard let d, let r = MontagePhoto.reduire(d) else { erreur = "Cette image n'a pas pu être lue."; return }
        erreur = nil
        photo.fond = r
        photo.decor.fond = .image
        photo.decor.marge = true
    }
}

/// Aperçu en direct, exactement de la forme de la photo, avec son contour en pointillés.
struct VueDirecte: View {
    let source: SourcePrise
    let cameraPhoto: CameraPhoto
    let filtre: FiltrePhoto
    let proportion: CGFloat
    var montree: UIImage?
    @ObservedObject private var direct: ImageDirecte

    init(source: SourcePrise, cameraPhoto: CameraPhoto, filtre: FiltrePhoto, proportion: CGFloat, montree: UIImage? = nil) {
        self.source = source
        self.cameraPhoto = cameraPhoto
        self.filtre = filtre
        self.proportion = proportion
        self.montree = montree
        _direct = ObservedObject(wrappedValue: cameraPhoto.direct)
    }

    var body: some View {
        Color(white: 0.12)
            .aspectRatio(proportion, contentMode: .fit)
            .overlay {
                if source == .dslr {
                    ApercuDSLR(proportion: proportion, filtre: filtre)
                } else {
                    ApercuCamera(session: cameraPhoto.session)
                    if let i = direct.image {
                        Image(uiImage: i).resizable().scaledToFill()
                    }
                }
            }
            .overlay {
                if let montree { Image(uiImage: montree).resizable().scaledToFill() }
            }
            .clipped()
            .overlay(Rectangle().stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 2, dash: [7, 5])))
    }
}

/// Photos déjà prises et photos restantes.
struct BandePoses: View {
    let poses: [UIImage]
    let total: Int
    let proportion: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<total, id: \.self) { i in
                Color(white: 0.2)
                    .frame(width: 66 * min(1.35, proportion), height: 66)
                    .overlay {
                        if i < poses.count {
                            Image(uiImage: poses[i]).resizable().scaledToFill()
                        } else {
                            Text("\(i + 1)").font(.headline).foregroundColor(.white)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(i == poses.count ? Color.accentColor : Color.white.opacity(0.35), lineWidth: i == poses.count ? 3 : 1))
            }
        }
    }
}

/// Avant la photo, les invités choisissent (selon les cases cochées) le format, le décor, puis le filtre en direct.
struct ChoixInvitesView: View {
    let evenement: EvenementLocal
    let source: SourcePrise
    let avant: Bool
    let cameraPhoto: CameraPhoto
    let importee: URL?
    let valider: (StylePhoto) -> Void

    @State var style = StylePhoto()
    @State var etape = 0
    @State var pret = false

    private var etapes: [ChoixInvite] {
        let c = evenement.reglages.choixDesInvites
        return ChoixInvite.allCases.filter { c.contains($0) && !($0 == .format && evenement.reglages.formatsProposes.count < 2) }
    }

    var body: some View {
        VStack(spacing: 18) {
            if pret, etapes.indices.contains(etape) {
                Text(titre).font(.largeTitle.bold()).foregroundColor(.white).padding(.top, 54)
                switch etapes[etape] {
                case .format: grilleFormats
                case .decor: grilleDecors
                case .filtre: ecranFiltre
                }
                if etape > 0 {
                    Button("Revenir au choix précédent") { etape -= 1 }.font(.headline).padding(.bottom, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
        .onAppear {
            style = evenement.stylePhoto
            pret = true
            if etapes.isEmpty { valider(style) }
        }
        .task {
            // La caméra s'ouvre pendant le choix : le filtre se voit en direct.
            guard etapes.contains(.filtre) else { return }
            if source == .iphone { try? await cameraPhoto.preparer(avant: avant) }
            if source == .dslr {
                try? await AppareilPhotoUSB.partage.preparer()
                await AppareilPhotoUSB.partage.demarrerApercu()
            }
        }
    }

    private var titre: String {
        switch etapes[etape] {
        case .format: return "Choisis ton format"
        case .decor: return "Choisis ton cadre"
        case .filtre: return "Choisis ton filtre"
        }
    }

    private func suivant() {
        if etape + 1 < etapes.count { etape += 1 } else { valider(style) }
    }

    private var colonnes: [GridItem] { [GridItem(.adaptive(minimum: 150), spacing: 18)] }

    private func carte(_ st: StylePhoto, _ nom: String) -> some View {
        VStack(spacing: 8) {
            ApercuFeuille(style: st).frame(height: 210)
            Text(nom).font(.headline).foregroundColor(.white)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.1)))
    }

    private var grilleFormats: some View {
        ScrollView {
            LazyVGrid(columns: colonnes, spacing: 18) {
                ForEach(evenement.reglages.formatsProposes) { f in
                    let st: StylePhoto = { var s = style; if f != s.format { s.decor = s.decor.pourAutreFormat }; s.format = f; return s }()
                    Button { style = st; suivant() } label: { carte(st, f.titreCourt + (f.poses > 1 ? " · \(f.poses) photos" : "")) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var grilleDecors: some View {
        var base = evenement.stylePhoto
        if style.format != base.format { base.decor = base.decor.pourAutreFormat }
        var l: [(String, StylePhoto)] = [("Celui de l'événement", StylePhoto(format: style.format, decor: base.decor, filtre: style.filtre, cadre: base.cadre, fond: base.fond, retouche: base.retouche))]
        for m in DecorPhoto.modeles where m.decor.avecTexte(de: base.decor) != base.decor {
            l.append((m.nom, StylePhoto(format: style.format, decor: m.decor.avecTexte(de: base.decor), filtre: style.filtre, retouche: base.retouche)))
        }
        return ScrollView {
            LazyVGrid(columns: colonnes, spacing: 18) {
                ForEach(l, id: \.0) { nom, st in
                    Button { style = st; suivant() } label: { carte(st, nom) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var ecranFiltre: some View {
        let z = style.format.emplacements(style.decor)[0]
        return VStack(spacing: 18) {
            if source == .photo {
                ApercuFeuille(style: style, photo: importee)
            } else {
                VueDirecte(source: source, cameraPhoto: cameraPhoto, filtre: style.filtre, proportion: z.width / z.height)
            }
            BandeFiltres(filtre: $style.filtre).environment(\.colorScheme, .dark)
            Button { suivant() } label: {
                Text("C'est parti !").font(.title.bold()).frame(maxWidth: 420, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .padding(.bottom, 8)
        }
        .onChange(of: style.filtre) { cameraPhoto.filtrer($0, style.retouche) }
        .onAppear { cameraPhoto.filtrer(style.filtre, style.retouche) }
    }
}
