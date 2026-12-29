import Foundation
import CoreGraphics

// Même format que evenements/<nom>/evenement.json utilisé par montage/montage360.py sur le PC.
// Toute clé absente prend la valeur par défaut, comme REGLAGES_PAR_DEFAUT côté Python.

enum DureeSegment: Codable, Equatable {
    case secondes(Double)
    case reste

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) {
            self = .secondes(d)
            return
        }
        let texte = try c.decode(String.self)
        if texte == "reste" {
            self = .reste
        } else if let d = Double(texte) {
            self = .secondes(d)
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "duree_s : un nombre ou \"reste\"")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .secondes(let d): try c.encode(d)
        case .reste: try c.encode("reste")
        }
    }
}

/// Type de séance choisi à la création de l'événement (décision de NicosS, 15/12/2026) :
/// on coche un ou plusieurs types ; chacun peut avoir son propre cadre.
enum TypeSeance: String, CaseIterable, Identifiable, Codable {
    case video360
    case photo
    case boomerang
    case gif

    var id: String { rawValue }

    var titre: String {
        switch self {
        case .video360: return "Vidéo 360"
        case .photo: return "Photo"
        case .boomerang: return "Boomerang"
        case .gif: return "GIF"
        }
    }

    var icone: String {
        switch self {
        case .video360: return "video.circle"
        case .photo: return "camera"
        case .boomerang: return "repeat"
        case .gif: return "photo.stack"
        }
    }

    /// Fin du nom de fichier dans sorties/ : 001-20261220-153012-360.mp4, …-photo.jpeg, …-boomerang.mp4, …-gif.gif
    /// (les photos sont en .jpeg : le .jpg est réservé aux vignettes des vidéos).
    var finNom: String {
        switch self {
        case .video360: return "360.mp4"
        case .photo: return "photo.jpeg"
        case .boomerang: return "boomerang.mp4"
        case .gif: return "gif.gif"
        }
    }

    /// Nom du fichier de cadre propre à ce type (la vidéo 360 garde « cadre »).
    var nomCadre: String { "cadre-\(rawValue).png" }

    /// Type d'un fichier de sorties/ d'après son nom.
    static func de(_ url: URL) -> TypeSeance {
        let n = url.lastPathComponent.lowercased()
        for t in [TypeSeance.photo, .boomerang, .gif] where n.hasSuffix(t.finNom) { return t }
        return .video360
    }

    /// Extensions des fichiers finis (photos et vidéos) rangés dans sorties/.
    static let extensionsSorties: Set<String> = ["mp4", "jpeg", "gif"]
    static func estSortie(_ url: URL) -> Bool { extensionsSorties.contains(url.pathExtension.lowercased()) }
    static func estImage(_ url: URL) -> Bool { ["jpeg", "jpg", "gif"].contains(url.pathExtension.lowercased()) }

    /// « photo », « vidéo », « GIF » pour les messages aux clients.
    static func motPour(_ url: URL) -> String {
        switch de(url) {
        case .photo: return "photo"
        case .gif: return "GIF"
        case .boomerang: return "vidéo boomerang"
        case .video360: return "vidéo 360"
        }
    }
}

/// Format des photos, choisi à la préparation de l'événement (décision de NicosS, 15/12/2026).
/// Tailles pour l'impression photo (300 points par pouce), sauf « Écran ».
enum FormatPhoto: String, CaseIterable, Identifiable, Codable {
    case ecran
    case vertical10x15
    case horizontal15x10
    case bandelette2
    case bandelette3
    case bandelette4
    case duo10x15
    case grille10x15

    var id: String { rawValue }

    var titre: String {
        switch self {
        case .ecran: return "Écran 9:16"
        case .vertical10x15: return "10×15 vertical"
        case .horizontal15x10: return "15×10 horizontal"
        case .bandelette2: return "Bandelette 5×15, 2 photos"
        case .bandelette3: return "Bandelette 5×15, 3 photos"
        case .bandelette4: return "Bandelette 5×15, 4 photos"
        case .duo10x15: return "Duo 10×15, 2 photos"
        case .grille10x15: return "Grille 10×15, 4 photos"
        }
    }

    /// Nom court sous le dessin du format.
    var titreCourt: String {
        switch self {
        case .ecran: return "Écran"
        case .vertical10x15: return "10×15"
        case .horizontal15x10: return "15×10"
        case .bandelette2: return "Bandelette 2"
        case .bandelette3: return "Bandelette 3"
        case .bandelette4: return "Bandelette 4"
        case .duo10x15: return "Duo"
        case .grille10x15: return "Grille 4"
        }
    }

    var largeur: Int {
        switch self {
        case .ecran: return 1080
        case .vertical10x15, .duo10x15, .grille10x15: return 1200
        case .horizontal15x10: return 1800
        case .bandelette2, .bandelette3, .bandelette4: return 600
        }
    }

    var hauteur: Int {
        switch self {
        case .ecran: return 1920
        case .horizontal15x10: return 1200
        default: return 1800
        }
    }

    /// Nombre de photos prises à la suite.
    var poses: Int {
        switch self {
        case .bandelette2, .duo10x15: return 2
        case .bandelette3: return 3
        case .bandelette4, .grille10x15: return 4
        default: return 1
        }
    }

    /// Emplacements des photos sur la feuille (origine en haut à gauche, en pixels).
    /// Le bas est laissé au texte ou au logo du cadre. Mêmes calculs sur la page PC (editeur/index.html).
    /// `marge` : photo seule posée sur son décor au lieu de remplir la feuille. Taille et position : voir DecorPhoto.
    func emplacements(_ d: DecorPhoto = DecorPhoto()) -> [CGRect] {
        let L = CGFloat(largeur), H = CGFloat(hauteur)
        guard poses > 1 || d.marge else { return [CGRect(x: 0, y: 0, width: L, height: H)] }
        let (marge, bas, colonnes) = grille
        let lignes = CGFloat(poses / colonnes), c = CGFloat(colonnes)
        let dl = L - 2 * marge, dh = H - marge - bas
        func borne(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { min(max(a, b), max(a, v)) }
        func ecart(_ dispo: CGFloat, _ n: CGFloat) -> CGFloat {
            n > 1 ? min(CGFloat(d.photoE) * marge, 0.7 * dispo / (n - 1) + 0.3 * marge) : 0
        }
        let ex = ecart(dl, c), ey = ecart(dh, lignes)
        // Les photos rétrécissent seulement si l'espacement ne laisse plus la place.
        let l = min((dl - (c - 1) * marge) / c * CGFloat(d.photoL), (dl - (c - 1) * ex) / c)
        let h = min((dh - (lignes - 1) * marge) / lignes * CGFloat(d.photoH), (dh - (lignes - 1) * ey) / lignes)
        let gl = c * l + (c - 1) * ex, gh = lignes * h + (lignes - 1) * ey, b = marge / 2
        let x0 = borne((L - gl) / 2 + CGFloat(d.photoX) * L, b, L - gl - b)
        let y0 = borne(marge + (dh - gh) / 2 + CGFloat(d.photoY) * H, b, H - gh - b)
        return (0..<poses).map { i in
            let p = i < d.photoPos.count ? d.photoPos[i] : DecorPhoto.Place()
            let x = x0 + CGFloat(i % colonnes) * (l + ex) + CGFloat(p.x) * L
            let y = y0 + CGFloat(i / colonnes) * (h + ey) + CGFloat(p.y) * H
            return CGRect(x: borne(x, b, L - l - b), y: borne(y, b, H - h - b), width: l, height: h)
        }
    }

    /// Marge, bas de la feuille laissé au texte et colonnes.
    private var grille: (CGFloat, CGFloat, Int) {
        switch self {
        case .bandelette2, .bandelette3: return (30, 300, 1)
        case .bandelette4: return (30, 220, 1)
        case .duo10x15: return (50, 230, 1)
        case .grille10x15: return (40, 220, 2)
        default: return (60, 220, 1)
        }
    }

    /// Plus grand espacement utile, en nombre de marges.
    var ecartMax: Double {
        let (marge, bas, colonnes) = grille
        let lignes = CGFloat(poses / colonnes)
        return lignes > 1 ? Double(0.7 * (CGFloat(hauteur) - marge - bas) / (lignes - 1) / marge + 0.3) : 1
    }

    /// Bande du texte quand rien n'a été déplacé.
    func bandeTexte(surPhoto: Bool) -> CGRect {
        let L = CGFloat(largeur), H = CGFloat(hauteur)
        let haut = surPhoto ? H - 240 : (emplacements(.pleineFeuille).map(\.maxY).max() ?? 0)
        return CGRect(x: L * 0.05, y: haut, width: L * 0.9, height: H - haut)
    }

    /// Temps entre deux photos d'une bandelette (décompte affiché).
    static let entrePoses = 7
}

struct Segment: Codable, Equatable {
    var dureeS: DureeSegment
    var vitesse: Double

    enum CodingKeys: String, CodingKey {
        case dureeS = "duree_s"
        case vitesse
    }
}

struct ReglagesCapture: Codable, Equatable {
    var dureeS: Double = 9.0
    var fpsConseille: Double = 240
    var compteAReboursS: Double = 3
    /// « Préparez-vous ! » affiché 3 s avant le décompte.
    var annonce = true
    var remarque: String?
    /// Temps laissé aux invités avant la prise, au choix dans l'événement.
    static let decomptes: [Double] = [3, 5, 10, 15]

    enum CodingKeys: String, CodingKey {
        case dureeS = "duree_s"
        case fpsConseille = "fps_conseille"
        case compteAReboursS = "compte_a_rebours_s"
        case annonce
        case remarque
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dureeS = try c.decodeIfPresent(Double.self, forKey: .dureeS) ?? 9.0
        fpsConseille = try c.decodeIfPresent(Double.self, forKey: .fpsConseille) ?? 240
        compteAReboursS = try c.decodeIfPresent(Double.self, forKey: .compteAReboursS) ?? 3
        annonce = try c.decodeIfPresent(Bool.self, forKey: .annonce) ?? true
        remarque = try c.decodeIfPresent(String.self, forKey: .remarque)
    }
}

struct ReglagesMontage: Codable, Equatable {
    var debutS: Double = 0
    var segments: [Segment] = [
        Segment(dureeS: .secondes(3), vitesse: 1),
        Segment(dureeS: .secondes(3), vitesse: 0.25),
        Segment(dureeS: .reste, vitesse: 1),
    ]
    var boomerang: Bool = true
    /// Nombre de fois que l'aller-retour est joué (boomerang de séance : 2, soit 10 s de vidéo).
    var repetitions: Int = 1

    enum CodingKeys: String, CodingKey {
        case debutS = "debut_s"
        case segments
        case boomerang
        case repetitions
    }

    init() {}

    init(from decoder: Decoder) throws {
        let defaut = ReglagesMontage()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        debutS = try c.decodeIfPresent(Double.self, forKey: .debutS) ?? defaut.debutS
        segments = try c.decodeIfPresent([Segment].self, forKey: .segments) ?? defaut.segments
        boomerang = try c.decodeIfPresent(Bool.self, forKey: .boomerang) ?? defaut.boomerang
        repetitions = max(1, try c.decodeIfPresent(Int.self, forKey: .repetitions) ?? 1)
    }
}

struct ReglagesCadrage: Codable, Equatable {
    var rotationCamera: Double = 0
    var zoom: Double = 1
    var decalageX: Double = 0
    var decalageY: Double = 0

    enum CodingKeys: String, CodingKey {
        case rotationCamera = "rotation_camera"
        case zoom
        case decalageX = "decalage_x"
        case decalageY = "decalage_y"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rotationCamera = try c.decodeIfPresent(Double.self, forKey: .rotationCamera) ?? 0
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        decalageX = try c.decodeIfPresent(Double.self, forKey: .decalageX) ?? 0
        decalageY = try c.decodeIfPresent(Double.self, forKey: .decalageY) ?? 0
    }
}

struct ReglagesSortie: Codable, Equatable {
    var largeur: Double = 1080
    var hauteur: Double = 1920
    var fps: Double = 30
    var qualite: String = "moyenne"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        largeur = try c.decodeIfPresent(Double.self, forKey: .largeur) ?? 1080
        hauteur = try c.decodeIfPresent(Double.self, forKey: .hauteur) ?? 1920
        fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? 30
        qualite = try c.decodeIfPresent(String.self, forKey: .qualite) ?? "moyenne"
    }
}

struct ReglagesMusique: Codable, Equatable {
    var fichier: String?
    var debutS: Double = 0
    var fonduDebutS: Double = 0
    var fonduFinS: Double = 2
    var volume: Double = 1

    enum CodingKeys: String, CodingKey {
        case fichier
        case debutS = "debut_s"
        case fonduDebutS = "fondu_debut_s"
        case fonduFinS = "fondu_fin_s"
        case volume
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fichier = try c.decodeIfPresent(String.self, forKey: .fichier)
        debutS = try c.decodeIfPresent(Double.self, forKey: .debutS) ?? 0
        fonduDebutS = try c.decodeIfPresent(Double.self, forKey: .fonduDebutS) ?? 0
        fonduFinS = try c.decodeIfPresent(Double.self, forKey: .fonduFinS) ?? 2
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
    }
}

struct Evenement: Codable, Equatable {
    var nom: String = "Nouvel événement"
    var date: String?
    var capture = ReglagesCapture()
    var montage = ReglagesMontage()
    var cadrage = ReglagesCadrage()
    var sortie = ReglagesSortie()
    var cadre: String?
    var musique: ReglagesMusique?
    /// Référence de l'événement (dépannage) : 360FWI-AAMMJJ-HHMM. Fixe une fois donnée.
    var reference: String?
    /// Identifiant de la galerie en ligne (= la référence, sauf pour les événements d'avant).
    var galerieId: String?
    /// Date de création (ISO 8601).
    var creeLe: String?
    /// Types de séance cochés (« video360 », « photo », « boomerang », « gif »). Absent = vidéo 360 seule.
    var types: [String]?
    /// Cadre propre à chaque type (nom du fichier dans le dossier). Absent = le cadre principal.
    var cadres: [String: String]?
    /// Format des photos (« ecran », « vertical10x15 »…). Absent = écran 9:16.
    var formatPhoto: String?
    /// Décor des photos fait dans l'app ou sur le PC (fond, forme, texte, autocollants).
    var decorPhoto: DecorPhoto?
    /// Grande photo posée derrière les photos (décor « Ma photo ») : nom du fichier dans le dossier.
    var fondPhoto: String?
    /// Filtre de départ (« original », « noirblanc »…).
    var filtrePhoto: String?
    /// Ce que les invités choisissent avant la photo (« format », « decor », « filtre »). Absent = rien.
    var choixInvites: [String]?
    /// Formats proposés aux invités. Absent = tous.
    var formatsInvites: [String]?
    /// Nombre de photos vendues avec l'événement (compteur « il reste … »). Absent = pas de compteur.
    var forfaitPhotos: Int?
    /// Derrière les invités : « flou », « couleur » ou « image ». Absent = le vrai décor.
    var fondDerriere: String?
    var fondDerriereCouleur: String?
    /// Nom du fichier dans le dossier de l'événement.
    var fondDerriereImage: String?
    /// Peau lissée : 1 léger, 2 moyen, 3 fort. Absent = sans.
    var beaute: Int?
    /// Questions posées aux invités après la photo ou la vidéo.
    var questions: [Question]?

    enum CodingKeys: String, CodingKey {
        case nom, date, capture, montage, cadrage, sortie, cadre, musique, reference, types, cadres
        case galerieId = "galerie_id"
        case creeLe = "cree_le"
        case formatPhoto = "format_photo"
        case decorPhoto = "decor_photo"
        case fondPhoto = "fond_photo"
        case filtrePhoto = "filtre_photo"
        case choixInvites = "choix_invites"
        case formatsInvites = "formats_invites"
        case forfaitPhotos = "forfait_photos"
        case fondDerriere = "fond_derriere"
        case fondDerriereCouleur = "fond_derriere_couleur"
        case fondDerriereImage = "fond_derriere_image"
        case beaute, questions
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nom = try c.decodeIfPresent(String.self, forKey: .nom) ?? "Événement"
        date = try c.decodeIfPresent(String.self, forKey: .date)
        capture = try c.decodeIfPresent(ReglagesCapture.self, forKey: .capture) ?? ReglagesCapture()
        montage = try c.decodeIfPresent(ReglagesMontage.self, forKey: .montage) ?? ReglagesMontage()
        cadrage = try c.decodeIfPresent(ReglagesCadrage.self, forKey: .cadrage) ?? ReglagesCadrage()
        sortie = try c.decodeIfPresent(ReglagesSortie.self, forKey: .sortie) ?? ReglagesSortie()
        cadre = try c.decodeIfPresent(String.self, forKey: .cadre)
        musique = try c.decodeIfPresent(ReglagesMusique.self, forKey: .musique)
        reference = try c.decodeIfPresent(String.self, forKey: .reference)
        galerieId = try c.decodeIfPresent(String.self, forKey: .galerieId)
        creeLe = try c.decodeIfPresent(String.self, forKey: .creeLe)
        types = try c.decodeIfPresent([String].self, forKey: .types)
        cadres = try c.decodeIfPresent([String: String].self, forKey: .cadres)
        formatPhoto = try c.decodeIfPresent(String.self, forKey: .formatPhoto)
        decorPhoto = try? c.decodeIfPresent(DecorPhoto.self, forKey: .decorPhoto)
        fondPhoto = try? c.decodeIfPresent(String.self, forKey: .fondPhoto)
        filtrePhoto = try? c.decodeIfPresent(String.self, forKey: .filtrePhoto)
        choixInvites = try? c.decodeIfPresent([String].self, forKey: .choixInvites)
        formatsInvites = try? c.decodeIfPresent([String].self, forKey: .formatsInvites)
        forfaitPhotos = try? c.decodeIfPresent(Int.self, forKey: .forfaitPhotos)
        fondDerriere = try? c.decodeIfPresent(String.self, forKey: .fondDerriere)
        fondDerriereCouleur = try? c.decodeIfPresent(String.self, forKey: .fondDerriereCouleur)
        fondDerriereImage = try? c.decodeIfPresent(String.self, forKey: .fondDerriereImage)
        beaute = try? c.decodeIfPresent(Int.self, forKey: .beaute)
        questions = try? c.decodeIfPresent([Question].self, forKey: .questions)
    }

    var filtreDesPhotos: FiltrePhoto { FiltrePhoto(rawValue: filtrePhoto ?? "") ?? .original }
    var choixDesInvites: Set<ChoixInvite> { Set((choixInvites ?? []).compactMap(ChoixInvite.init)) }
    var formatsProposes: [FormatPhoto] {
        let l = FormatPhoto.allCases.filter { formatsInvites?.contains($0.rawValue) ?? true }
        return l.isEmpty ? [formatDesPhotos] : l
    }

    var formatDesPhotos: FormatPhoto { FormatPhoto(rawValue: formatPhoto ?? "") ?? .ecran }

    /// Types cochés, dans l'ordre habituel ; au moins la vidéo 360.
    var typesSeance: [TypeSeance] {
        let l = TypeSeance.allCases.filter { (types ?? [TypeSeance.video360.rawValue]).contains($0.rawValue) }
        return l.isEmpty ? [.video360] : l
    }

    /// Cadre à poser pour ce type : le sien s'il en a un, sinon le cadre principal.
    func cadre(pour t: TypeSeance) -> String? {
        if t != .video360, let c = cadres?[t.rawValue], !c.isEmpty { return c }
        return cadre
    }

    /// Réglages de montage pour un boomerang ou un GIF : prise courte accélérée, aller-retour, sans musique.
    func pourSeance(_ t: TypeSeance) -> Evenement {
        guard t == .boomerang || t == .gif else { return self }
        var e = self
        e.cadre = cadre(pour: t)
        e.musique = nil
        e.montage.debutS = 0
        e.montage.segments = [Segment(dureeS: .reste, vitesse: 2)]
        e.montage.boomerang = true
        e.montage.repetitions = t == .boomerang ? 2 : 1
        return e
    }

    /// Durée filmée pour un boomerang (5 s, demande de NicosS le 28/12/2026 : le temps de sauter à plusieurs) ou un GIF (2 s).
    static func dureePriseCourte(_ t: TypeSeance) -> Double { t == .boomerang ? 5 : 2 }

    static let formatDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let formatAffichage: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .long
        return f
    }()

    /// Date de l'événement (début de la journée, heure locale).
    var dateEvenement: Date? {
        guard let date else { return nil }
        return Evenement.formatDate.date(from: date)
    }

    var dateTexte: String {
        guard let d = dateEvenement else { return "sans date" }
        return Evenement.formatAffichage.string(from: d)
    }

    /// Résumé lisible des segments, ex. « 3 s normal · 3 s ×4 · reste normal ».
    var resumeMontage: String {
        montage.segments.map { s in
            let duree: String
            switch s.dureeS {
            case .reste: duree = "reste"
            case .secondes(let d): duree = String(format: "%g s", d)
            }
            let vitesse = abs(s.vitesse - 1) < 0.001 ? "normal" : String(format: "ralenti ×%g", 1 / s.vitesse)
            return "\(duree) \(vitesse)"
        }.joined(separator: " · ") + (montage.boomerang ? " · puis à l'envers" : "")
    }
}
