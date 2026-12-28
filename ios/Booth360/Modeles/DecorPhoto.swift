import CoreGraphics
import CoreImage
import Foundation
import UIKit

/// Décor des photos fait dans l'app (sans PNG) : fond, forme des photos, texte et autocollants.
/// Rangé dans evenement.json (« decor_photo ») ; la page PC lit et écrit les mêmes valeurs.
struct DecorPhoto: Codable, Equatable {
    enum Fond: String, CaseIterable, Identifiable, Codable {
        case uni, rayures, pois, vichy, confettis, degrade, image
        var id: String { rawValue }
        var titre: String {
            switch self {
            case .uni: return "Uni"
            case .rayures: return "Rayures"
            case .pois: return "Pois"
            case .vichy: return "Vichy"
            case .confettis: return "Confettis"
            case .degrade: return "Dégradé"
            case .image: return "Ma photo"
            }
        }
    }

    enum Forme: String, CaseIterable, Identifiable, Codable {
        case rectangle, arrondi, ovale
        var id: String { rawValue }
        var titre: String {
            switch self {
            case .rectangle: return "Droite"
            case .arrondi: return "Arrondie"
            case .ovale: return "Ovale"
            }
        }
    }

    enum Police: String, CaseIterable, Identifiable, Codable {
        case elegante, moderne, manuscrite
        var id: String { rawValue }
        var titre: String {
            switch self {
            case .elegante: return "Élégante"
            case .moderne: return "Moderne"
            case .manuscrite: return "Manuscrite"
            }
        }
        func police(_ taille: CGFloat) -> UIFont {
            let nom: String
            switch self {
            case .elegante: nom = "Didot"
            case .moderne: nom = "AvenirNext-DemiBold"
            case .manuscrite: nom = "SnellRoundhand-Bold"
            }
            return UIFont(name: nom, size: taille) ?? .systemFont(ofSize: taille, weight: .semibold)
        }
    }

    /// Position : centre, en part de la feuille (0 à 1). Taille : en part de la largeur.
    struct Autocollant: Codable, Equatable, Identifiable {
        var id = UUID()
        var emoji: String
        var x: Double
        var y: Double
        var taille: Double = 0.16
        var angle: Double = 0
        /// Image ou logo posé sur le cadre (PNG ou JPEG en base64), à la place de l'emoji.
        var image: String?

        enum CodingKeys: String, CodingKey { case emoji, x, y, taille, angle, image }

        static func == (a: Autocollant, b: Autocollant) -> Bool {
            a.emoji == b.emoji && a.x == b.x && a.y == b.y && a.taille == b.taille && a.angle == b.angle && a.image == b.image
        }

        private static let lues = NSCache<NSString, UIImage>()
        var uiImage: UIImage? {
            guard let image else { return nil }
            if let i = Self.lues.object(forKey: image as NSString) { return i }
            guard let d = Data(base64Encoded: image), let i = UIImage(data: d), i.size.width > 0 else { return nil }
            Self.lues.setObject(i, forKey: image as NSString)
            return i
        }
    }

    /// Décalage d'une photo, en part de la feuille.
    struct Place: Codable, Equatable {
        var x = 0.0
        var y = 0.0
    }

    var fond: Fond = .uni
    var couleur1 = "#FFFFFF"
    var couleur2 = "#F4B6C2"
    var forme: Forme = .rectangle
    var texte = ""
    var sousTexte = ""
    var couleurTexte = "#222222"
    var police: Police = .elegante
    /// Photo seule : laisse voir le décor autour. Les formats à plusieurs photos ont toujours leurs marges.
    var marge = false
    var autocollants: [Autocollant] = []
    /// Fond « Ma photo » : agrandissement (1 = remplit juste la feuille), position (0 à 1) et voile clair (0 à 0,8).
    var imageZoom = 1.0
    var imageX = 0.5
    var imageY = 0.5
    var imageVoile = 0.0
    /// Taille des photos : part de la taille maximale (0,3 à 1). Position : décalage du groupe, en part de la feuille.
    var photoL = 1.0
    var photoH = 1.0
    var photoX = 0.0
    var photoY = 0.0
    /// Espacement entre les photos (en nombre de marges), décalage de chaque photo, puis du texte.
    var photoE = 1.0
    var photoPos: [Place] = []
    var texteX = 0.0
    var texteY = 0.0
    static var pleineFeuille: DecorPhoto { var d = DecorPhoto(); d.marge = true; return d }

    enum CodingKeys: String, CodingKey {
        case fond, couleur1, couleur2, forme, texte, police, marge, autocollants
        case sousTexte = "sous_texte"
        case couleurTexte = "couleur_texte"
        case imageZoom = "image_zoom"
        case imageX = "image_x"
        case imageY = "image_y"
        case imageVoile = "image_voile"
        case photoL = "photo_l"
        case photoH = "photo_h"
        case photoX = "photo_x"
        case photoY = "photo_y"
        case photoE = "photo_e"
        case photoPos = "photo_pos"
        case texteX = "texte_x"
        case texteY = "texte_y"
    }

    init() {}

    init(fond: Fond, _ c1: String, _ c2: String, forme: Forme = .rectangle, texte ct: String = "#222222",
         police: Police = .elegante, autocollants: [Autocollant] = []) {
        self.fond = fond
        couleur1 = c1
        couleur2 = c2
        self.forme = forme
        couleurTexte = ct
        self.police = police
        marge = true
        self.autocollants = autocollants
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func t(_ k: CodingKeys, _ d: String) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? d }
        fond = Fond(rawValue: t(.fond, "")) ?? .uni
        couleur1 = t(.couleur1, "#FFFFFF")
        couleur2 = t(.couleur2, "#F4B6C2")
        forme = Forme(rawValue: t(.forme, "")) ?? .rectangle
        texte = t(.texte, "")
        sousTexte = t(.sousTexte, "")
        couleurTexte = t(.couleurTexte, "#222222")
        police = Police(rawValue: t(.police, "")) ?? .elegante
        marge = (try? c.decodeIfPresent(Bool.self, forKey: .marge)) ?? false
        autocollants = (try? c.decodeIfPresent([Autocollant].self, forKey: .autocollants)) ?? []
        func n(_ k: CodingKeys, _ d: Double) -> Double { (try? c.decodeIfPresent(Double.self, forKey: k)) ?? d }
        imageZoom = max(1, n(.imageZoom, 1))
        imageX = n(.imageX, 0.5)
        imageY = n(.imageY, 0.5)
        imageVoile = n(.imageVoile, 0)
        photoL = min(1, max(0.3, n(.photoL, 1)))
        photoH = min(1, max(0.3, n(.photoH, 1)))
        photoX = n(.photoX, 0)
        photoY = n(.photoY, 0)
        photoE = max(0, n(.photoE, 1))
        photoPos = (try? c.decodeIfPresent([Place].self, forKey: .photoPos)) ?? []
        texteX = n(.texteX, 0)
        texteY = n(.texteY, 0)
    }

    /// Le même style, avec le texte, les images posées, la taille et la place des photos d'un autre décor.
    func avecTexte(de d: DecorPhoto) -> DecorPhoto {
        var n = self
        n.texte = d.texte
        n.sousTexte = d.sousTexte
        n.autocollants += d.autocollants.filter { $0.image != nil }
        n.placesDe(d)
        return n
    }

    mutating func placesDe(_ d: DecorPhoto) {
        photoL = d.photoL
        photoH = d.photoH
        photoX = d.photoX
        photoY = d.photoY
        photoE = d.photoE
        photoPos = d.photoPos
        texteX = d.texteX
        texteY = d.texteY
    }

    /// Les places données photo par photo ne valent que pour leur format.
    var pourAutreFormat: DecorPhoto {
        var n = self
        n.photoPos = []
        return n
    }

    /// Amène le coin d'une photo (ou du groupe si `i` est nil) en `p`, en pixels de la feuille, sans sortir.
    mutating func deplacer(_ i: Int?, vers p: CGPoint, _ f: FormatPhoto) {
        let L = CGFloat(f.largeur), H = CGFloat(f.hauteur), k = i ?? 0
        marge = true
        func avec(_ x: CGFloat, _ y: CGFloat) -> DecorPhoto {
            var n = self
            if let i {
                while n.photoPos.count < f.poses { n.photoPos.append(Place()) }
                n.photoPos[i] = Place(x: Double(x), y: Double(y))
            } else {
                n.photoPos = []
                n.photoX = Double(x)
                n.photoY = Double(y)
            }
            return n
        }
        let z0 = f.emplacements(avec(0, 0))[k]
        let z = f.emplacements(avec((p.x - z0.minX) / L, (p.y - z0.minY) / H))[k]
        var dx = (z.minX - z0.minX) / L
        if abs(dx) < 0.02 { dx = 0 }
        let r = avec(dx, (z.minY - z0.minY) / H)
        if i == nil { photoX = r.photoX; photoY = r.photoY } else { photoPos = r.photoPos }
    }

    enum Cote { case haut, milieu, bas }

    /// Photos en haut, au milieu ou en bas ; le texte se met dans la place laissée libre.
    mutating func placer(_ cote: Cote, _ f: FormatPhoto) {
        photoX = 0
        photoY = 0
        photoPos = []
        texteX = 0
        texteY = 0
        marge = true
        guard cote != .milieu else { return }
        let H = CGFloat(f.hauteur)
        deplacer(nil, vers: CGPoint(x: f.emplacements(self)[0].minX, y: cote == .bas ? H : 0), f)
        let z = f.emplacements(self), bande = f.bandeTexte(surPhoto: false)
        let centre = cote == .bas ? z[0].minY - bande.height / 2 : z[z.count - 1].maxY + bande.height / 2
        texteY = Double((centre - bande.midY) / H)
    }

    struct Modele: Identifiable {
        let nom: String
        let decor: DecorPhoto
        var id: String { nom }
    }

    private static func coins(_ a: String, _ b: String) -> [Autocollant] {
        [Autocollant(emoji: a, x: 0.09, y: 0.05, angle: -15), Autocollant(emoji: b, x: 0.91, y: 0.05, angle: 15),
         Autocollant(emoji: b, x: 0.08, y: 0.8, angle: 12), Autocollant(emoji: a, x: 0.92, y: 0.8, angle: -12)]
    }

    static let modeles: [Modele] = [
        Modele(nom: "Blanc", decor: DecorPhoto(fond: .uni, "#FFFFFF", "#FFFFFF")),
        Modele(nom: "Noir et or", decor: DecorPhoto(fond: .uni, "#141414", "#C9A24B", texte: "#D9B65C")),
        Modele(nom: "Vichy rose", decor: DecorPhoto(fond: .vichy, "#FFF7F9", "#F08CA6", forme: .arrondi, texte: "#8C2F4B")),
        Modele(nom: "Rayures bleues", decor: DecorPhoto(fond: .rayures, "#F5FAFF", "#A9CBE8", forme: .ovale, texte: "#234A6B")),
        Modele(nom: "Champagne", decor: DecorPhoto(fond: .degrade, "#FBF4E6", "#E2C99A", forme: .arrondi, texte: "#6B4E1F", police: .manuscrite)),
        Modele(nom: "Tropical", decor: DecorPhoto(fond: .degrade, "#0F6B5C", "#F2A541", forme: .arrondi, texte: "#FFFFFF", police: .moderne, autocollants: coins("🌴", "🌺"))),
        Modele(nom: "Confettis", decor: DecorPhoto(fond: .confettis, "#FFFFFF", "#E4405F", forme: .arrondi, texte: "#222222", police: .moderne)),
        Modele(nom: "Cœurs", decor: DecorPhoto(fond: .pois, "#FFF1F3", "#F7C6D0", forme: .ovale, texte: "#B3224A", police: .manuscrite, autocollants: coins("❤️", "💍"))),
        Modele(nom: "Nwèl", decor: DecorPhoto(fond: .rayures, "#A3182B", "#8A1022", forme: .arrondi, texte: "#FFFFFF", police: .manuscrite, autocollants: coins("🎄", "⭐️"))),
    ]
}

/// Filtres proposés aux invités, visibles en direct avant la photo.
enum FiltrePhoto: String, CaseIterable, Identifiable, Codable {
    case original, noirblanc, film, vintage, vif, chaud

    var id: String { rawValue }

    var titre: String {
        switch self {
        case .original: return "Original"
        case .noirblanc: return "Noir et blanc"
        case .film: return "Film"
        case .vintage: return "Vintage"
        case .vif: return "Vif"
        case .chaud: return "Chaud"
        }
    }

    static let contexte = CIContext()

    func appliquer(_ i: CIImage) -> CIImage {
        switch self {
        case .original:
            return i
        case .noirblanc:
            return i.applyingFilter("CIPhotoEffectMono")
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.06])
        case .film:
            return i.applyingFilter("CIPhotoEffectChrome")
        case .vintage:
            return i.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.35])
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.7, kCIInputRadiusKey: 1.6])
        case .vif:
            return i.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.3, kCIInputContrastKey: 1.07])
        case .chaud:
            return i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.05, y: 0, z: 0, w: 0),
                                                                  "inputBVector": CIVector(x: 0, y: 0, z: 0.9, w: 0)])
        }
    }

    func appliquer(_ c: CGImage) -> CGImage {
        guard self != .original else { return c }
        let i = CIImage(cgImage: c)
        return Self.contexte.createCGImage(appliquer(i), from: i.extent) ?? c
    }
}

/// Ce que les invités choisissent eux-mêmes avant la photo.
enum ChoixInvite: String, CaseIterable, Identifiable {
    case format, decor, filtre
    var id: String { rawValue }
    var titre: String {
        switch self {
        case .format: return "Le format"
        case .decor: return "Le décor"
        case .filtre: return "Le filtre"
        }
    }
}

/// Format, décor et filtre d'une séance photo : ceux de l'événement, ou ceux choisis par les invités.
struct StylePhoto: Equatable {
    var format: FormatPhoto = .ecran
    var decor = DecorPhoto()
    var filtre: FiltrePhoto = .original
    /// Cadre PNG de l'événement, posé par-dessus s'il a la forme du format.
    var cadre: URL?
    /// Grande photo de l'événement, pour le fond « Ma photo ».
    var fond: URL?
    /// Fond derrière les invités et peau lissée.
    var retouche = RetouchePhoto()
}

extension EvenementLocal {
    var urlFondPhoto: URL? {
        guard let f = reglages.fondPhoto, !f.isEmpty else { return nil }
        return dossier.appendingPathComponent(f)
    }

    var retouchePhoto: RetouchePhoto {
        var r = RetouchePhoto()
        r.fond = RetouchePhoto.Fond(rawValue: reglages.fondDerriere ?? "") ?? .aucun
        if let c = reglages.fondDerriereCouleur { r.couleur = c }
        if let f = reglages.fondDerriereImage, !f.isEmpty { r.image = dossier.appendingPathComponent(f) }
        r.beaute = min(3, max(0, reglages.beaute ?? 0))
        return r
    }

    var stylePhoto: StylePhoto {
        StylePhoto(format: reglages.formatDesPhotos, decor: reglages.decorPhoto ?? DecorPhoto(),
                   filtre: reglages.filtreDesPhotos, cadre: urlCadre(pour: .photo), fond: urlFondPhoto, retouche: retouchePhoto)
    }
}

/// Tous les réglages photo du formulaire « Nouvel événement ».
struct ReglagesPhoto: Equatable {
    static let nomFond = "fond-photo.jpg"

    var format: FormatPhoto = .ecran
    var decor = DecorPhoto()
    var filtre: FiltrePhoto = .original
    var choix: Set<ChoixInvite> = []
    var formats: Set<FormatPhoto> = Set(FormatPhoto.allCases)
    var fond: Data?
    /// Photos vendues (0 : pas de compteur).
    var forfait = 0
    var retouche = RetouchePhoto()
    /// Questions posées aux invités (tous types de séance).
    var questions: [Question] = []

    init() {}

    init(_ e: EvenementLocal) {
        let r = e.reglages
        format = r.formatDesPhotos
        decor = r.decorPhoto ?? DecorPhoto()
        filtre = r.filtreDesPhotos
        choix = r.choixDesInvites
        formats = Set(r.formatsProposes)
        forfait = r.forfaitPhotos ?? 0
        retouche = e.retouchePhoto
        retouche.donnees = retouche.image.flatMap { try? Data(contentsOf: $0) }
        retouche.image = nil
        questions = r.questions ?? []
        fond = e.urlFondPhoto.flatMap { try? Data(contentsOf: $0) }
    }

    func ecrire(dans r: inout Evenement, dossier: URL) throws {
        r.formatPhoto = format.rawValue
        r.forfaitPhotos = forfait > 0 ? forfait : nil
        r.decorPhoto = decor == DecorPhoto() ? nil : decor
        r.filtrePhoto = filtre == .original ? nil : filtre.rawValue
        r.choixInvites = choix.isEmpty ? nil : ChoixInvite.allCases.filter { choix.contains($0) }.map(\.rawValue)
        r.formatsInvites = formats.count == FormatPhoto.allCases.count ? nil : FormatPhoto.allCases.filter { formats.contains($0) }.map(\.rawValue)
        r.beaute = retouche.beaute > 0 ? retouche.beaute : nil
        r.questions = questions.isEmpty ? nil : questions
        r.fondDerriere = retouche.fond == .aucun ? nil : retouche.fond.rawValue
        r.fondDerriereCouleur = retouche.fond == .couleur ? retouche.couleur : nil
        let derriere = dossier.appendingPathComponent(RetouchePhoto.nomImage)
        if let d = retouche.donnees, retouche.fond == .image {
            try d.write(to: derriere, options: .atomic)
            r.fondDerriereImage = RetouchePhoto.nomImage
        } else {
            try? FileManager.default.removeItem(at: derriere)
            r.fondDerriereImage = nil
        }
        let u = dossier.appendingPathComponent(Self.nomFond)
        if let fond, decor.fond == .image {
            try fond.write(to: u, options: .atomic)
            r.fondPhoto = Self.nomFond
        } else {
            try? FileManager.default.removeItem(at: u)
            r.fondPhoto = nil
        }
    }
}
