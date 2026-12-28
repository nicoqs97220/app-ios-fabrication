import SwiftUI

/// Clôture d'un événement (demande de NicosS) : rien n'est clôturé tant que tout n'est pas en ligne.
/// 1. envoi des vidéos qui manquent ; 2. vérification en ligne de chaque vidéo ;
/// 3. envois aux clients tous faits ; 4. choix : effacer les vidéos de l'iPhone ou les garder.
struct ClotureView: View {
    let evenement: EvenementLocal
    let fin: () -> Void

    @Environment(\.dismiss) var fermer
    @ObservedObject var envois = EnvoisEnAttente.partage

    enum Etat: Equatable {
        case envoi(Int, Int)
        case verification
        case pasDeReseau(Int)
        case clientsRestants(Int)
        case choix(Int)
        case termine
        case erreur(String)
    }

    @State var etat: Etat = .envoi(0, 0)
    @State var attendre = false

    private var dossier: URL { evenement.dossier }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let ref = evenement.reglages.reference {
                    Text("Référence \(ref)").font(.footnote.monospaced()).foregroundColor(.secondary)
                }
                Spacer()
                contenu
                Spacer()
            }
            .padding()
            .navigationTitle("Clôturer l'événement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if etat != .termine { Button("Plus tard") { attendre = false; fermer() } }
                }
            }
        }
        .interactiveDismissDisabled()
        .task { await derouler() }
    }

    @ViewBuilder private var contenu: some View {
        switch etat {
        case .envoi(let faits, let total):
            ProgressView(value: total == 0 ? 0 : Double(faits), total: Double(max(total, 1)))
                .frame(width: 240)
            Text(total == 0 ? "Préparation…" : "Envoi des vidéos : \(faits) / \(total)").font(.title3)
        case .verification:
            ProgressView()
            Text("Vérification en ligne de chaque vidéo…").font(.title3)
        case .pasDeReseau(let n):
            Image(systemName: "wifi.slash").font(.system(size: 44)).foregroundColor(.orange)
            Text("Pas de connexion : \(n) vidéo\(n > 1 ? "s" : "") pas encore envoyée\(n > 1 ? "s" : "").\nL'événement ne peut pas être clôturé.")
                .multilineTextAlignment(.center)
            if attendre {
                ProgressView()
                Text("J'attends la connexion. Laisse l'app ouverte : la clôture continue toute seule.")
                    .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
            } else {
                Button("Attendre la connexion") {
                    attendre = true
                    Task { await boucleAttente() }
                }
                .buttonStyle(.borderedProminent)
            }
        case .clientsRestants(let n):
            Image(systemName: "person.crop.circle.badge.exclamationmark").font(.system(size: 44)).foregroundColor(.orange)
            Text("Toutes les vidéos sont en ligne, mais \(n) envoi\(n > 1 ? "s" : "") à un client (WhatsApp, Mail, SMS) n'\(n > 1 ? "ont" : "a") pas été confirmé\(n > 1 ? "s" : "").")
                .multilineTextAlignment(.center)
            ForEach(EnvoisClients.restants(dossier)) { e in
                Text("\(e.canal.titre) · \(e.contact) · vidéo \(e.video.prefix(3))").font(.footnote)
            }
            Text("Ouvre la vidéo concernée dans l'événement et touche « Envoyer », puis reviens clôturer.")
                .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
        case .choix(let n):
            Image(systemName: "checkmark.seal.fill").font(.system(size: 48)).foregroundColor(.green)
            Text("Tout est en ligne : \(n) vidéo\(n > 1 ? "s" : "") vérifiée\(n > 1 ? "s" : "").").font(.title3)
            Text("En ligne, les vidéos restent 30 jours. Si tu effaces l'\(Appareil.nom), il ne restera plus rien après ces 30 jours.")
                .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
            Button(role: .destructive) { cloturer(effacer: true) } label: {
                Text("Effacer les vidéos de l'\(Appareil.nom)").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            Button { cloturer(effacer: false) } label: {
                Text("Garder les vidéos sur l'\(Appareil.nom)").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        case .termine:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundColor(.green)
            Text("Événement clôturé.").font(.title3)
            if let g = Galerie.lienGalerie(evenement: dossier), let qr = Galerie.qr(g) {
                Image(uiImage: qr).interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: 180).padding(8).background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Text("Galerie de l'événement (30 jours)").font(.footnote).foregroundColor(.secondary)
            }
            Button("Terminer") { fin(); fermer() }.buttonStyle(.borderedProminent)
        case .erreur(let m):
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundColor(.yellow)
            Text(m).multilineTextAlignment(.center)
            Button("Réessayer") { Task { await derouler() } }.buttonStyle(.borderedProminent)
        }
    }

    private func boucleAttente() async {
        while attendre {
            await derouler()
            if case .pasDeReseau = etat {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            } else {
                attendre = false
            }
        }
    }

    @MainActor
    private func derouler() async {
        guard Galerie.configuree else {
            etat = .erreur("La galerie en ligne n'est pas réglée dans cette version de l'app : impossible de vérifier les envois.")
            return
        }
        // 1. Envoi de ce qui manque.
        let total = envois.videosNonEnvoyees(dans: dossier).count
        etat = .envoi(0, total)
        let restants = await envois.envoyerTout(evenement: dossier) { faits, tot in
            DispatchQueue.main.async { etat = .envoi(faits, tot) }
        }
        if restants > 0 {
            Journal.ajouter(dossier, "Clôture refusée : \(restants) vidéo(s) pas encore en ligne (pas de réseau)")
            etat = .pasDeReseau(restants); return
        }

        // 2. Vérification en ligne : chaque vidéo de l'iPhone doit être dans la galerie.
        etat = .verification
        let videos = (try? FileManager.default.contentsOfDirectory(at: evenement.dossierSorties, includingPropertiesForKeys: nil))?
            .filter { TypeSeance.estSortie($0) } ?? []
        let enLigne: Set<String>
        do {
            enLigne = try await Galerie.fichiersEnLigne(evenement: dossier)
        } catch {
            etat = .pasDeReseau(videos.count)
            return
        }
        let manquantes = videos.filter { !enLigne.contains(Galerie.nomEnLigne($0)) }
        if !manquantes.isEmpty {
            // Marquée envoyée mais absente en ligne : on oublie le lien et on renvoie.
            for v in manquantes {
                try? FileManager.default.removeItem(at: v.deletingPathExtension().appendingPathExtension("galerie.json"))
            }
            let reste = await envois.envoyerTout(evenement: dossier) { _, _ in }
            if reste > 0 { etat = .pasDeReseau(reste); return }
            let encore = (try? await Galerie.fichiersEnLigne(evenement: dossier)) ?? []
            let absentes = videos.filter { !encore.contains(Galerie.nomEnLigne($0)) }.count
            if absentes > 0 {
                etat = .erreur("\(absentes) vidéo\(absentes > 1 ? "s" : "") toujours absente\(absentes > 1 ? "s" : "") de la galerie après un nouvel envoi.")
                return
            }
        }

        // 3. Envois aux clients.
        let clients = EnvoisClients.restants(dossier).count
        if clients > 0 {
            Journal.ajouter(dossier, "Clôture refusée : \(clients) envoi(s) client pas confirmé(s)")
            etat = .clientsRestants(clients); return
        }

        etat = .choix(videos.count)
    }

    private func cloturer(effacer: Bool) {
        let fm = FileManager.default
        if effacer { Cloture.effacerVideos(evenement, journal: false) }
        // Coordonnées des clients : seulement pour l'envoi, effacées à la clôture.
        try? fm.removeItem(at: EnvoisClients.fichier(dossier))
        Cloture.marquer(dossier, videosEffacees: effacer)
        Journal.ajouter(dossier, "Événement clôturé : toutes les vidéos vérifiées en ligne · " + (effacer ? "vidéos effacées de l'\(Appareil.nom)" : "vidéos gardées sur l'\(Appareil.nom)") + " · coordonnées clients effacées")
        EnvoisEnAttente.partage.majCompte()
        EvenementsEnLigne.partage.aSauvegarder(evenement)   // la clôture remonte sur le PC et les autres iPhones
        etat = .termine
    }
}

enum Cloture {
    struct Info: Codable {
        let date: Date
        let videosEffacees: Bool
        var par: String? = nil     // « PC » : clôturé sur le PC, les vidéos s'effacent toutes seules une fois vérifiées
    }

    static func fichier(_ dossier: URL) -> URL { dossier.appendingPathComponent("cloture.json") }

    static func info(_ dossier: URL) -> Info? {
        guard let d = try? Data(contentsOf: fichier(dossier)) else { return nil }
        return try? JSONDecoder().decode(Info.self, from: d)
    }

    static func marquer(_ dossier: URL, videosEffacees: Bool) {
        try? JSONEncoder().encode(Info(date: Date(), videosEffacees: videosEffacees, par: info(dossier)?.par)).write(to: fichier(dossier))
    }

    /// Clôture faite ailleurs (PC ou autre téléphone) : même date, vidéos gardées ici.
    static func marquer(_ dossier: URL, dateEnLigne: String, par: String?) {
        let date = ISO8601DateFormatter().date(from: dateEnLigne) ?? Date()
        try? JSONEncoder().encode(Info(date: date, videosEffacees: false, par: par)).write(to: fichier(dossier))
    }

    /// Bouton « Effacer les vidéos de l'iPhone » d'un événement clôturé : même vérification que la clôture du PC.
    @MainActor
    static func effacerApresVerification(_ evenement: EvenementLocal) async throws {
        func refus(_ m: String) -> NSError {
            NSError(domain: "Cloture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Rien n'est effacé : " + m])
        }
        guard let e = await SuiviCloture.verifierEtEffacer(evenement) else {
            throw refus("une séance ou une vidéo est ouverte. Ferme-la et réessaie.")
        }
        switch e.etat {
        case "fait":
            return
        case "clients":
            let s = e.clients > 1 ? "s" : ""
            throw refus("\(e.clients) envoi\(s) à un client pas encore confirmé\(s). Ouvre la vidéo concernée et touche « Envoyer ».")
        default:
            let s = e.restantes > 1 ? "s" : ""
            throw refus("\(e.restantes) vidéo\(s) pas encore vérifiée\(s) en ligne. Réessaie avec du réseau.")
        }
    }

    /// Libère la place sur l'iPhone : vidéos, prises brutes et vidéos retirées de la galerie.
    /// Appelé à la clôture (« Effacer ») ou plus tard sur un événement clôturé (tout est déjà vérifié en ligne).
    /// `garder` : prises brutes à laisser sur l'iPhone. Une vidéo retirée avant d'avoir été envoyée est gardée aussi.
    static func effacerVideos(_ evenement: EvenementLocal, journal: Bool = true, garder: [URL] = []) {
        let fm = FileManager.default
        try? fm.removeItem(at: evenement.dossierSorties)
        let aGarder = Set(garder.map { $0.lastPathComponent })
        let prises = (try? fm.contentsOfDirectory(at: evenement.dossierPrises, includingPropertiesForKeys: nil)) ?? []
        for p in prises where !aGarder.contains(p.lastPathComponent) { try? fm.removeItem(at: p) }
        let dossierRetirees = evenement.dossier.appendingPathComponent("retirees", isDirectory: true)
        let retirees = (try? fm.contentsOfDirectory(at: dossierRetirees, includingPropertiesForKeys: nil)) ?? []
        for v in retirees where TypeSeance.estSortie(v) && Galerie.estEnvoyee(v) {
            let base = v.deletingPathExtension()
            for f in [v, base.appendingPathExtension("galerie.json"), base.appendingPathExtension("jpg")] {
                try? fm.removeItem(at: f)
            }
        }
        if let i = info(evenement.dossier), !i.videosEffacees {
            try? JSONEncoder().encode(Info(date: i.date, videosEffacees: true, par: i.par)).write(to: fichier(evenement.dossier))
        }
        if journal { Journal.ajouter(evenement.dossier, "Vidéos effacées de l'\(Appareil.nom) après la clôture (déjà en ligne)") }
        EnvoisEnAttente.partage.majCompte()
    }
}
