import Foundation
import MetricKit
import UIKit
import os

/// Mouchard de plantage (18/12/2026, l'app se fermait à la fin du montage).
/// - Pendant une séance, chaque étape est écrite tout de suite dans un petit fichier,
///   avec la mémoire encore libre : s'il y a plantage, on sait où et dans quel état.
/// - iOS donne son rapport de plantage (MetricKit) à la réouverture suivante.
/// Les deux sont envoyés à la galerie (dossier « plantages/ ») dès qu'il y a du réseau.
/// Aucune donnée de client dedans.
final class Mouchard: NSObject, MXMetricManagerSubscriber {
    static let partage = Mouchard()

    private static let fichier: URL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("mouchard-seance.txt")
    private static let file = DispatchQueue(label: "booth360.mouchard")
    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// Une ligne d'étape, écrite immédiatement (elle reste même si l'app plante juste après).
    static func note(_ texte: String) {
        let libre = os_proc_available_memory() / 1_048_576
        let ligne = "\(format.string(from: Date()))  \(texte)  · mémoire libre \(libre) Mo\n"
        file.sync {
            guard let d = ligne.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: fichier) {
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: d)
                try? h.close()
            } else {
                try? d.write(to: fichier)
            }
        }
    }

    /// Seulement si une séance est en cours (sinon un simple envoi au démarrage créait un faux rapport).
    static func noteSiSeance(_ texte: String) {
        guard FileManager.default.fileExists(atPath: fichier.path) else { return }
        note(texte)
    }

    /// Séance terminée normalement : la trace est effacée.
    static func seanceFinie() {
        file.sync { try? FileManager.default.removeItem(at: fichier) }
    }

    /// À l'ouverture de l'app : envoie la trace d'une séance qui ne s'est pas terminée, puis écoute iOS.
    func demarrer() {
        if let trace = try? String(contentsOf: Self.fichier, encoding: .utf8), !trace.isEmpty {
            Self.seanceFinie()
            envoyer(type: "seance", texte: "Séance pas terminée (plantage ou app fermée) :\n" + trace)
        }
        MXMetricManager.shared.add(self)
        // Rapports déjà livrés par iOS mais pas encore envoyés.
        for p in MXMetricManager.shared.pastDiagnosticPayloads { traiter(p) }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads { traiter(p) }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {}

    /// Rapport demandé par l'app (liaison avec l'appareil photo) : étapes techniques, aucune donnée de client.
    func rapport(type: String, texte: String, fini: ((Bool) -> Void)? = nil) {
        envoyer(type: type, texte: texte, fini: fini)
    }

    private func traiter(_ p: MXDiagnosticPayload) {
        guard !(p.crashDiagnostics ?? []).isEmpty || !(p.hangDiagnostics ?? []).isEmpty else { return }
        let cle = "mouchard.envoye.\(Int(p.timeStampEnd.timeIntervalSince1970))"
        guard !UserDefaults.standard.bool(forKey: cle) else { return }
        let texte = String(data: p.jsonRepresentation(), encoding: .utf8) ?? "{}"
        envoyer(type: "ios", texte: texte) { ok in
            if ok { UserDefaults.standard.set(true, forKey: cle) }
        }
    }

    private func envoyer(type: String, texte: String, fini: ((Bool) -> Void)? = nil) {
        guard let adresse = Galerie.adresse, let jeton = Galerie.jeton else { fini?(false); return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        var machine = utsname()
        uname(&machine)
        let modele = withUnsafeBytes(of: &machine.machine) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
        let entete = "App \(version) · \(modele) · iOS \(UIDevice.current.systemVersion) · reçu le \(Date())\n\n"
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let nom = "\(f.string(from: Date()))-\(type)-\(UUID().uuidString.prefix(6)).txt"
        guard let url = URL(string: "\(adresse)/ev/\(jeton)/plantages/\(nom)") else { fini?(false); return }
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "PUT"
        req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data((entete + texte).utf8)
        URLSession.shared.dataTask(with: req) { _, r, _ in
            fini?((r as? HTTPURLResponse)?.statusCode == 200)
        }.resume()
    }
}
