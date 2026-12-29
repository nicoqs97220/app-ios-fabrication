import SwiftUI

#if !CLIENT
/// Gestion de « Mon Photobooth Perso » dans 360 FWI App (administrateur) : mêmes informations que sur la page du PC.
@MainActor
final class ClientsPerso: ObservableObject {
    static let partage = ClientsPerso()

    struct Resume: Decodable, Identifiable {
        let reference: String; let identifiant: String; let pseudo: String; let nom: String; let mail: String; let telephone: String; let date_fete: String
        let etat: String; let fin: Double; let vu: Double; let attente: Int; let problemes: Int; let dernier_probleme: String; let fetes: Int; let anciens: String
        var id: String { identifiant }
    }
    struct Fiche: Decodable {
        struct Achat: Decodable, Identifiable { let id: String; let titre: String; let achete: Double; let demarre: Double; let fin: Double; let prix: Double?; let monnaie: String?; let revoque: Double }
        struct Fete: Decodable, Identifiable { let ref: String; let nom: String; let date: String; let photos: Int; let forfait: Int; let fichiers: Int; let octets: Double; let galerie: String; var id: String { ref } }
        struct Probleme: Decodable { let texte: String; let le: Double }
        let reference: String; let identifiant: String; let pseudo: String; let nom: String; let mail: String; let telephone: String; let date_fete: String; let etat: String; let fin: Double
        let offert_jusqua: Double; let coupe: Bool; let code: String?; let note: String; let achats: [Achat]; let fetes: [Fete]; let problemes: [Probleme]; let attente: Int; let vu: Double
        struct Telephone: Decodable, Identifiable { let id: String; let modele: String; let vu: Double }
        struct Acces: Decodable { let le: Double; let modele: String; let moyen: String; let resultat: String }
        struct Message: Decodable { let texte: String; let le: Double }
        let qr: String?; let qr_actif: Bool?; let verrou_le: Double?; let verrou_modele: String?; let max_appareils: Int?
        let telephones: [Telephone]?; let acces: [Acces]?; let messages: [Message]?
    }

    @Published private(set) var liste: [Resume] = []
    @Published private(set) var erreur: String?

    static func titre(_ e: String) -> (String, Color) {
        switch e {
        case "actif": return ("Actif", .green)
        case "reserve": return ("Payé, pas démarré", .blue)
        case "termine": return ("Terminé", .secondary)
        case "coupe": return ("Coupé", .red)
        case "verrou": return ("Bloqué : plus de 2 appareils", .red)
        case "supprime": return ("Compte supprimé", .secondary)
        default: return ("Compte créé, pas de forfait", .orange)
        }
    }

    static func appeler<T: Decodable>(_ chemin: String, _ type: T.Type, corps: [String: Any]? = nil) async throws -> T {
        guard let a = Galerie.adresse, let j = Galerie.jeton, let u = URL(string: "\(a)/ev/\(j)/clients\(chemin)") else { throw ErreurMontage.message("Ce téléphone n'a pas encore reçu sa clé.") }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let corps { r.httpMethod = "PUT"; r.httpBody = try JSONSerialization.data(withJSONObject: corps); r.setValue("application/json", forHTTPHeaderField: "content-type") }
        let (d, rep) = try await URLSession.shared.data(for: r)
        guard (rep as? HTTPURLResponse)?.statusCode == 200 else {
            throw ErreurMontage.message(((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["erreur"] as? String ?? "Le serveur a refusé.")
        }
        return try JSONDecoder().decode(T.self, from: d)
    }

    func actualiser() async {
        struct L: Decodable { let clients: [Resume] }
        do { liste = try await Self.appeler("", L.self).clients; erreur = nil } catch { self.erreur = error.localizedDescription }
    }
}

private func jour(_ ms: Double) -> String { ms > 4_099_000_000_000 ? "sans fin" : ms > 0 ? Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .shortened) : "jamais" }

struct ClientsView: View {
    @ObservedObject var clients = ClientsPerso.partage
    @State private var recherche = ""
    private var vus: [ClientsPerso.Resume] {
        recherche.isEmpty ? clients.liste : clients.liste.filter { [$0.nom, $0.mail, $0.telephone, $0.identifiant, $0.pseudo, $0.reference, $0.anciens].joined(separator: " ").localizedCaseInsensitiveContains(recherche) }
    }
    var body: some View {
        List {
            if let e = clients.erreur { Text(e).foregroundColor(.orange) }
            if clients.liste.isEmpty && clients.erreur == nil { Text("Aucun client pour l'instant. Ils apparaissent ici dès que leur compte est créé.").foregroundColor(.secondary) }
            ForEach(vus) { c in
                NavigationLink { FicheClientView(id: c.identifiant) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(c.nom).font(.headline); Spacer(); Text(ClientsPerso.titre(c.etat).0).font(.caption.bold()).foregroundColor(ClientsPerso.titre(c.etat).1) }
                        Text(c.reference).font(.caption.monospaced().bold())
                        Text([c.mail, c.telephone].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundColor(.secondary)
                        if c.fin > 0 { Text("Fin : \(jour(c.fin))").font(.caption).foregroundColor(.secondary) }
                        if c.problemes > 0 { Label(c.dernier_probleme, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.red) }
                    }
                }
            }
        }
        .searchable(text: $recherche, prompt: "Nom, mail, téléphone, identifiant")
        .navigationTitle("Mon Photobooth Perso")
        .refreshable { await clients.actualiser() }
        .task { await clients.actualiser() }
    }
}

struct FicheClientView: View {
    let id: String
    @State private var f: ClientsPerso.Fiche?
    @State private var erreur: String?
    @State private var question: (titre: String, corps: [String: Any])?
    @State private var partage: ElementsPartage?

    private func lire(_ corps: [String: Any]? = nil) async {
        do { f = try await ClientsPerso.appeler("/\(id)", ClientsPerso.Fiche.self, corps: corps); erreur = nil } catch { self.erreur = error.localizedDescription }
        if corps != nil { await ClientsPerso.partage.actualiser() }
    }

    var body: some View {
        List {
            if let erreur { Text(erreur).foregroundColor(.red) }
            if let f {
                if !f.problemes.isEmpty {
                    Section("Problèmes") {
                        ForEach(Array(f.problemes.enumerated()), id: \.offset) { _, p in Label("\(p.texte) (\(jour(p.le)))", systemImage: "exclamationmark.triangle.fill").foregroundColor(.red) }
                        Button("Marquer comme réglés") { Task { await lire(["problemes_regles": true]) } }
                    }
                }
                Section {
                    LabeledContent("État") { Text(ClientsPerso.titre(f.etat).0).bold().foregroundColor(ClientsPerso.titre(f.etat).1) }
                    LabeledContent("Fin de l'accès", value: f.fin > 0 ? jour(f.fin) : "aucun accès")
                    LabeledContent("Date de l'événement", value: f.date_fete.isEmpty ? "non donnée" : f.date_fete)
                    if !f.mail.isEmpty, let u = URL(string: "mailto:\(f.mail)") { Link(f.mail, destination: u) }
                    if !f.telephone.isEmpty, let u = URL(string: "tel:\(f.telephone.filter { $0.isNumber || $0 == "+" })") { Link(f.telephone, destination: u) }
                    LabeledContent("Vu la dernière fois", value: jour(f.vu))
                    if f.attente > 0 { LabeledContent("Photos en attente d'envoi", value: "\(f.attente)") }
                }
                Section("Identifiant et mot de passe") {
                    LabeledContent("Référence (fixe)") { Text(f.reference).font(.body.monospaced().bold()).textSelection(.enabled) }
                    LabeledContent("Identifiant") { Text(f.pseudo).font(.body.monospaced()).textSelection(.enabled) }
                    LabeledContent("Mot de passe") { Text(f.code ?? "illisible").font(.body.monospaced()).textSelection(.enabled) }
                    Button("Envoyer au client") { partage = ElementsPartage(elements: ["Mon Photobooth Perso, by 360 FWI\nIdentifiant : \(f.pseudo)\nMot de passe : \(f.code ?? "")"]) }
                    Button("Donner un nouveau mot de passe") { question = ("Nouveau mot de passe ? L'ancien ne marchera plus et le client devra se reconnecter.", ["nouveau_code": true]) }
                }
                SectionQRClient(f: f, question: $question, partage: $partage)
                Section("Achats") {
                    if f.achats.isEmpty { Text("Aucun achat.").foregroundColor(.secondary) }
                    ForEach(f.achats) { a in
                        VStack(alignment: .leading) {
                            Text(a.titre + (a.prix.map { String(format: " · %.2f %@", $0, a.monnaie ?? "") } ?? "")).font(.headline)
                            Text(a.revoque > 0 ? "Remboursé" : a.demarre > 0 ? "Démarré le \(jour(a.demarre)), fin le \(jour(a.fin))" : "Acheté le \(jour(a.achete)), pas démarré").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    if f.offert_jusqua > 0 { Text("Jours offerts jusqu'au \(jour(f.offert_jusqua))").font(.footnote) }
                    Menu("Offrir des jours") { ForEach([1, 3, 7, 30], id: \.self) { n in Button("\(n) jour\(n > 1 ? "s" : "")") { question = ("Offrir \(n) jour\(n > 1 ? "s" : "") à \(f.nom) ?", ["offrir_jours": n]) } } }
                    if f.offert_jusqua > 0 { Button("Retirer les jours offerts", role: .destructive) { question = ("Retirer les jours offerts ?", ["offrir_jours": 0]) } }
                }
                Section("Ses événements") {
                    if f.fetes.isEmpty { Text("Aucun événement préparé.").foregroundColor(.secondary) }
                    ForEach(f.fetes) { e in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(e.nom).font(.headline)
                            Text("\(e.date) · \(e.photos)\(e.forfait > 0 ? " / \(e.forfait)" : "") photos · \(e.fichiers) en ligne · \(String(format: "%.0f Mo", e.octets / 1_000_000))").font(.caption).foregroundColor(.secondary)
                            HStack {
                                if let u = URL(string: e.galerie) { Link("Ouvrir la galerie", destination: u) }
                                Spacer()
                                Button("QR code") { partage = ElementsPartage(elements: ImageQR.elements(ImageQR.carte(lien: e.galerie, titre: e.nom, sousTitre: "Toutes les photos de l'événement"), e.galerie)) }
                            }.buttonStyle(.borderless).font(.subheadline)
                        }
                    }
                }
                Section {
                    Button(f.coupe ? "Rouvrir l'accès" : "Couper l'accès", role: f.coupe ? nil : .destructive) {
                        question = (f.coupe ? "Rouvrir l'accès de \(f.nom) ?" : "Couper l'accès de \(f.nom) ? Il ne pourra plus faire ni envoyer de photos.", ["coupe": !f.coupe])
                    }
                }
            } else if erreur == nil { ProgressView() }
        }
        .navigationTitle(f?.nom ?? "Client").navigationBarTitleDisplayMode(.inline)
        .task { await lire() }.refreshable { await lire() }
        .sheet(item: $partage) { p in FeuillePartage(elements: p.elements) }
        .confirmationDialog(question?.titre ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible) {
            Button("Oui") { let c = question?.corps ?? [:]; question = nil; Task { await lire(c) } }
            Button("Non", role: .cancel) { question = nil }
        }
    }
}

/// QR de connexion, appareils du client, blocage et messages (décisions de NicosS, 28/12/2026).
private struct SectionQRClient: View {
    let f: ClientsPerso.Fiche
    @Binding var question: (titre: String, corps: [String: Any])?
    @Binding var partage: ElementsPartage?

    var body: some View {
        Section {
            if let v = f.verrou_le, v > 0 {
                Label("Bloqué le \(jour(v)) : un 3e appareil (\(f.verrou_modele ?? "")) a essayé de se connecter.", systemImage: "lock.fill").foregroundColor(.red)
                Button("Débloquer le compte") { question = ("Débloquer ? Les 2 appareils d'avant remarchent, le 3e reste refusé.", ["debloquer": true]) }.font(.headline)
            }
            if let q = f.qr, !q.isEmpty {
                if let i = Galerie.qr(q) {
                    Image(uiImage: i).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 200).padding(8).background(Color.white).cornerRadius(8).frame(maxWidth: .infinity)
                }
                Button("Envoyer le QR au client") {
                    let carte = ImageQR.carte(lien: q, titre: "Mon Photobooth Perso", sousTitre: "2 appareils au maximum")
                    partage = ElementsPartage(elements: ImageQR.elements(carte, "Mon Photobooth Perso : scanne ce QR code dans l'application, ou ouvre ce lien sur ton téléphone. 2 appareils au maximum : avec un 3e, tous les appareils sont bloqués.\n\(q)"))
                }
                Button("Désactiver ce QR", role: .destructive) { question = ("Désactiver ce QR ? Plus personne ne peut se connecter avec. Les appareils déjà connectés continuent.", ["qr_actif": false]) }
            } else {
                Label("QR désactivé", systemImage: "qrcode").foregroundColor(.red)
                Button("Réactiver ce QR") { question = ("Réactiver ce QR ?", ["qr_actif": true]) }
            }
            Button("Nouveau QR (changement de téléphone)") { question = ("Donner un nouveau QR ? L'ancien ne marche plus et ses appareils sont retirés : il devra scanner le nouveau.", ["nouveau_qr": true]) }
        } header: { Text("QR code de connexion") } footer: { Text("2 appareils au maximum. Si un 3e continue malgré l'avertissement, tous les appareils sont bloqués.") }
        Section("Ses appareils (\(f.telephones?.count ?? 0) sur \(f.max_appareils ?? 2))") {
            if (f.telephones ?? []).isEmpty { Text("Aucun appareil connecté.").foregroundColor(.secondary) }
            ForEach(f.telephones ?? []) { t in
                HStack {
                    VStack(alignment: .leading) { Text(t.modele); Text("Vu : \(jour(t.vu))").font(.caption).foregroundColor(.secondary) }
                    Spacer()
                    Button("Retirer", role: .destructive) { question = ("Retirer cet appareil ? Il devra se reconnecter, et sa place se libère.", ["retirer_appareil": t.id]) }.buttonStyle(.borderless)
                }
            }
            if let l = f.acces, !l.isEmpty {
                DisclosureGroup("Utilisation du QR et des connexions") {
                    ForEach(Array(l.enumerated()), id: \.offset) { _, a in
                        VStack(alignment: .leading) {
                            Text(a.resultat).foregroundColor(a.resultat.contains("refusé") || a.resultat.contains("prévenu") ? .red : .primary)
                            Text("\(jour(a.le)) · \(a.modele) · \(a.moyen)").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        if let m = f.messages, !m.isEmpty {
            Section("Ses messages") {
                ForEach(Array(m.enumerated()), id: \.offset) { _, x in
                    VStack(alignment: .leading) { Text(x.texte).textSelection(.enabled); Text(jour(x.le)).font(.caption).foregroundColor(.secondary) }
                }
            }
        }
    }
}
#endif
