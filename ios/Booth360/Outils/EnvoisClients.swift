import Foundation

/// Demandes d'envoi des clients (WhatsApp, Mail, SMS) gardées dans l'événement jusqu'à ce
/// qu'elles soient faites : rien n'est perdu, même sans réseau. Effacées à la clôture.
struct EnvoiClient: Codable, Identifiable, Equatable {
    enum Canal: String, Codable, CaseIterable, Identifiable {
        case whatsapp, mail, sms
        var id: String { rawValue }
        var titre: String {
            switch self {
            case .whatsapp: return "WhatsApp"
            case .mail: return "Mail"
            case .sms: return "SMS"
            }
        }
        var icone: String {
            switch self {
            case .whatsapp: return "message.circle.fill"
            case .mail: return "envelope.fill"
            case .sms: return "bubble.left.fill"
            }
        }
    }

    var id = UUID()
    let video: String          // nom du fichier dans sorties/
    let canal: Canal
    let contact: String        // +596696123456 ou adresse e-mail
    var date = Date()
    var fait = false
}

enum EnvoisClients {
    static func fichier(_ dossierEvenement: URL) -> URL {
        dossierEvenement.appendingPathComponent("envois-clients.json")
    }

    static func charger(_ dossierEvenement: URL) -> [EnvoiClient] {
        guard let d = try? Data(contentsOf: fichier(dossierEvenement)) else { return [] }
        return (try? JSONDecoder().decode([EnvoiClient].self, from: d)) ?? []
    }

    static func enregistrer(_ liste: [EnvoiClient], _ dossierEvenement: URL) {
        try? JSONEncoder().encode(liste).write(to: fichier(dossierEvenement), options: .atomic)
    }

    static func ajouter(_ e: EnvoiClient, _ dossierEvenement: URL) {
        var l = charger(dossierEvenement)
        l.append(e)
        enregistrer(l, dossierEvenement)
        Journal.ajouter(dossierEvenement, "Envoi client demandé : \(e.canal.titre) · vidéo \(e.video)")
    }

    static func marquerFait(_ id: UUID, _ dossierEvenement: URL) {
        var l = charger(dossierEvenement)
        if let i = l.firstIndex(where: { $0.id == id }) {
            l[i].fait = true
            Journal.ajouter(dossierEvenement, "Envoi client fait : \(l[i].canal.titre) · vidéo \(l[i].video)")
        }
        enregistrer(l, dossierEvenement)
    }

    static func restants(_ dossierEvenement: URL) -> [EnvoiClient] {
        charger(dossierEvenement).filter { !$0.fait }
    }

    /// Numéro au format international sans espaces : indicatif + numéro sans le 0 du début.
    static func numero(indicatif: String, saisie: String) -> String? {
        var chiffres = saisie.filter(\.isNumber)
        if saisie.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return chiffres.count >= 8 ? chiffres : nil }
        if chiffres.hasPrefix("00") { chiffres.removeFirst(2); return chiffres.count >= 8 ? chiffres : nil }
        if chiffres.hasPrefix("0") { chiffres.removeFirst() }
        guard chiffres.count >= 6 else { return nil }
        return indicatif.filter(\.isNumber) + chiffres
    }

    static func mailValide(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let at = t.firstIndex(of: "@") else { return false }
        return t[t.index(after: at)...].contains(".") && !t.contains(" ") && t.first != "@"
    }

    // MARK: - Textes envoyés au client

    static func texteCourt(evenement: String, liens: Galerie.Liens, quoi: String = "vidéo 360") -> String {
        "Bonjour ! Voici votre \(quoi) de « \(evenement) », par \(Marque.signature) : \(liens.video)\nDisponible 30 jours, pensez à l'enregistrer."
    }

    static func sujetMail(evenement: String, quoi: String = "vidéo 360") -> String {
        "Votre \(quoi) – \(evenement)"
    }

    static func corpsMail(evenement: String, liens: Galerie.Liens, quoi: String = "vidéo 360") -> String {
        """
        Bonjour,

        Voici votre \(quoi) de « \(evenement) », par \(Marque.signature) :
        \(liens.video)

        Toutes les photos et vidéos de l'événement : \(liens.galerie)

        Elles restent disponibles 30 jours : pensez à télécharger la vôtre.

        À bientôt,
        \(Marque.signature)
        """
    }
}
