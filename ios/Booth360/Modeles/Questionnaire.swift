import Foundation

/// Question posée aux invités après leur photo ou leur vidéo (demande de NicosS, 28/12/2026).
/// Rangée dans evenement.json (« questions ») ; la page PC lit et écrit les mêmes valeurs.
struct Question: Codable, Equatable, Identifiable {
    enum Genre: String, CaseIterable, Identifiable, Codable {
        case texte, choix, note, mail, telephone
        var id: String { rawValue }
        var titre: String {
            switch self {
            case .texte: return "Texte libre"
            case .choix: return "Choix dans une liste"
            case .note: return "Note de 1 à 5"
            case .mail: return "Adresse mail"
            case .telephone: return "Téléphone"
            }
        }
    }

    static let maximum = 8

    var id = UUID().uuidString
    var texte = ""
    var genre: Genre = .texte
    var choix: [String] = []
    var obligatoire = false

    enum CodingKeys: String, CodingKey { case id, texte, genre, choix, obligatoire }

    init(texte: String = "", genre: Genre = .texte, choix: [String] = [], obligatoire: Bool = false) {
        self.texte = texte; self.genre = genre; self.choix = choix; self.obligatoire = obligatoire
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        texte = (try? c.decode(String.self, forKey: .texte)) ?? ""
        genre = (try? c.decode(Genre.self, forKey: .genre)) ?? .texte
        choix = (try? c.decode([String].self, forKey: .choix)) ?? []
        obligatoire = (try? c.decode(Bool.self, forKey: .obligatoire)) ?? false
    }

    /// Prête à être posée : un texte, et au moins deux réponses s'il s'agit d'un choix.
    var valable: Bool { !texte.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (genre != .choix || choix.count >= 2) }

    func accepte(_ r: String) -> Bool {
        let t = r.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return !obligatoire }
        switch genre {
        case .mail: return EnvoisClients.mailValide(t)
        case .telephone: return t.filter(\.isNumber).count >= 9
        default: return true
        }
    }
}

/// Réponses d'un invité, gardées dans le dossier de l'événement (reponses.json), sur cet appareil seulement.
struct ReponseInvite: Codable, Equatable, Identifiable {
    struct Ligne: Codable, Equatable { var question: String; var reponse: String }
    var id = UUID().uuidString
    var date = Date()
    var fichier: String
    var lignes: [Ligne]
}

enum Reponses {
    static func fichier(_ dossier: URL) -> URL { dossier.appendingPathComponent("reponses.json") }

    static func lire(_ dossier: URL) -> [ReponseInvite] {
        (try? Data(contentsOf: fichier(dossier))).flatMap { try? JSONDecoder().decode([ReponseInvite].self, from: $0) } ?? []
    }

    static func ajouter(_ r: ReponseInvite, _ dossier: URL) throws {
        try JSONEncoder().encode(lire(dossier) + [r]).write(to: fichier(dossier), options: .atomic)
    }

    static func effacer(_ dossier: URL) { try? FileManager.default.removeItem(at: fichier(dossier)) }

    /// Tableau pour Excel ou Numbers : une ligne par invité, une colonne par question.
    static func csv(_ l: [ReponseInvite]) -> String {
        var questions: [String] = []
        for r in l { for x in r.lignes where !questions.contains(x.question) { questions.append(x.question) } }
        func champ(_ s: String) -> String {
            // Une réponse qui commence comme une formule reste du texte dans Excel.
            let sur = "=+-@\t".contains(s.first ?? " ") ? "'" + s : s
            return "\"" + sur.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let d = DateFormatter()
        d.locale = Locale(identifier: "fr_FR")
        d.dateFormat = "dd/MM/yyyy HH:mm"
        var t = "\u{FEFF}" + (["Date", "Photo ou vidéo"] + questions).map(champ).joined(separator: ";") + "\r\n"
        for r in l {
            t += ([d.string(from: r.date), r.fichier] + questions.map { q in r.lignes.first { $0.question == q }?.reponse ?? "" }).map(champ).joined(separator: ";") + "\r\n"
        }
        return t
    }

    static func exporter(_ dossier: URL, nom: String) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Réponses \(nom.replacingOccurrences(of: "/", with: "-")).csv")
        do { try csv(lire(dossier)).write(to: u, atomically: true, encoding: .utf8); return u } catch { return nil }
    }
}
