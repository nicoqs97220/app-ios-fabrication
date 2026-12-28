import Foundation
import UserNotifications

/// Installée depuis le PC avec iloader et un identifiant Apple gratuit, l'app ne marche que 7 jours.
/// Décision de NicosS (13/12/2026) : à chaque création ou import d'événement, l'app rappelle de brancher
/// l'iPhone au PC et de réinstaller l'app avec iloader (7 jours de plus, les événements restent).
/// On lit la date de fin dans le profil embarqué (embedded.mobileprovision), réécrit à chaque réinstallation.
/// On ne s'y fie que si elle est dans le futur.
enum ExpirationApp {
    static let dateDuProfil: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let debut = data.range(of: Data("<?xml".utf8)),
              let fin = data.range(of: Data("</plist>".utf8)),
              debut.lowerBound < fin.upperBound
        else { return nil }
        let plist = data.subdata(in: debut.lowerBound..<fin.upperBound)
        guard let dico = try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any]
        else { return nil }
        return dico["ExpirationDate"] as? Date
    }()

    /// Date de fin sûre, ou nil si on ne peut pas la connaître.
    static var dateConnue: Date? {
        guard let d = dateDuProfil, d > Date() else { return nil }
        return d
    }

    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM 'à' HH'h'mm"
        return f
    }()

    static func texte(_ d: Date) -> String { format.string(from: d) }

    static var texteBandeau: String {
        if let d = dateConnue {
            let jours = Calendar.current.dateComponents([.day], from: Date(), to: d).day ?? 0
            return "L'app marche jusqu'au \(texte(d)) (encore \(jours) j). Pour 7 jours de plus : iPhone branché au PC, iloader › Importer IPA."
        }
        if dateDuProfil == nil {
            return "Version de test : date de fin inconnue."
        }
        return "Date de fin inconnue : réinstalle l'app depuis le PC avec iloader avant le prochain événement."
    }

    /// Étape à faire sur le PC (mots exacts de la fenêtre iloader).
    static let etapePC = """
    Sur le PC :
    1. Branche l'iPhone au PC avec le câble et déverrouille-le.
    2. Ouvre iloader.
    3. Dans « iDevice », sélectionne ton iPhone.
    4. Clique « Importer IPA » et choisis Booth360.ipa (dossier D:\\360FWI-Booth360\\app-iphone).
    L'app repart pour 7 jours. Tes événements restent dans l'iPhone.
    """

    /// Message montré à CHAQUE création ou import d'événement : état + étape PC.
    static func messageCreation(pour dateEvenement: Date?) -> String {
        if let alerte = alerte(pour: dateEvenement) {
            return alerte + "\n\n" + etapePC
        }
        if let d = dateConnue {
            return "L'app marche jusqu'au \(texte(d)) : cet événement est couvert. Pour repartir sur 7 jours avant l'événement :\n\n" + etapePC
        }
        return "Avant l'événement, renouvelle l'app (elle ne marche que 7 jours) :\n\n" + etapePC
    }

    /// Message à montrer à la création d'un événement, ou nil si tout va bien.
    static func alerte(pour dateEvenement: Date?) -> String? {
        guard let dateEvenement else { return nil }
        let cal = Calendar.current
        guard let finEvenement = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: dateEvenement)),
              finEvenement > Date()
        else { return nil }
        if let d = dateConnue {
            if d >= finEvenement { return nil }
            return "L'app s'arrête le \(texte(d)), avant la fin de l'événement. Branche l'\(Appareil.nom) au PC et réinstalle l'app avec iloader avant l'événement."
        }
        return "Date de fin de l'app inconnue : branche l'\(Appareil.nom) au PC et réinstalle l'app avec iloader avant l'événement."
    }

    /// Rappel la veille de l'événement à 18 h (notification locale, sans compte ni serveur).
    static func programmerRappel(nom: String, date: Date) {
        let cal = Calendar.current
        guard let veille = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: date)),
              let rappel = cal.date(bySettingHour: 18, minute: 0, second: 0, of: veille),
              rappel > Date()
        else { return }
        let centre = UNUserNotificationCenter.current()
        centre.requestAuthorization(options: [.alert, .sound]) { accorde, _ in
            guard accorde else { return }
            let contenu = UNMutableNotificationContent()
            contenu.title = "Demain : \(nom)"
            contenu.body = "Si ce n'est pas fait : branche l'\(Appareil.nom) au PC et réinstalle 360 FWI App avec iloader (Importer IPA)."
            contenu.sound = .default
            let declencheur = UNCalendarNotificationTrigger(
                dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: rappel), repeats: false)
            let id = "rappel-" + Bibliotheque.slug(nom) + "-" + Evenement.formatDate.string(from: date)
            centre.add(UNNotificationRequest(identifier: id, content: contenu, trigger: declencheur))
        }
    }
}
