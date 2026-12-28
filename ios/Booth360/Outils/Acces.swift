import Foundation
import SwiftUI

/// Accès à l'app : identifiant + code donnés par NicosS sur la page du PC (onglet « Accès à l'app »).
/// Sans accès, l'app reste fermée. Deux types : « hotesse » (faire tourner la borne, rien modifier)
/// et « complet » (administrateur : tout). Le code n'est jamais gardé sur l'iPhone : seulement une
/// session, revérifiée sur le serveur à chaque ouverture. Type changé → appliqué ; code changé ou
/// accès retiré → l'app redemande le code. Sans réseau, l'accès en cours est gardé.
///
/// 0.5.8 : la clé principale n'est plus dans l'app. Le serveur donne à chaque téléphone sa propre clé
/// (Galerie.jeton), avec les droits de son accès ; NicosS peut couper un seul téléphone depuis le PC.
/// Un iPhone déjà connecté la reçoit tout seul à la première ouverture avec Internet, sans retaper le code.
@MainActor
final class Acces: ObservableObject {
    static let partage = Acces()

    @Published private(set) var connecte = false
    @Published private(set) var role = "hotesse"
    @Published private(set) var nom: String?
    @Published private(set) var message: String?

    /// Administrateur (mode complet).
    var complet: Bool { Marque.client || (connecte && role == "complet") }
    var titreRole: String { role == "complet" ? "Administrateur" : "Hôtesse" }

    private let cleId = "acces.identifiant"
    private let cleSession = "acces.session"
    private let cleNom = "acces.nom"
    private let cleRole = "acces.role"

    private init() {
        let d = UserDefaults.standard
        if d.string(forKey: cleSession) != nil, let id = d.string(forKey: cleId) {
            connecte = true
            nom = d.string(forKey: cleNom) ?? id
            role = d.string(forKey: cleRole) ?? "hotesse"
        }
    }

    private struct Reponse: Decodable {
        let ok: Bool?
        let nom: String?
        let identifiant: String?
        let role: String?
        let session: String?
        let erreur: String?
        let cle: String?
    }

    /// Numéro au hasard de ce téléphone (créé une fois) et son modèle, pour la liste de la page du PC.
    private static var appareil: String {
        let d = UserDefaults.standard
        if let a = d.string(forKey: "acces.appareil") { return a }
        let a = String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16))
        d.set(a, forKey: "acces.appareil")
        return a
    }

    private static var modele: String {
        var machine = utsname()
        uname(&machine)
        return withUnsafeBytes(of: &machine.machine) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Clé reçue : on la garde, et tout ce qui attendait repart (envois, événements, gestion).
    private func recevoir(_ cle: String?) {
        guard let cle, !cle.isEmpty else { return }
        Galerie.garderJeton(cle)
        EnvoisEnAttente.partage.relancer()
        EvenementsEnLigne.partage.actualiser()
        if complet { Task { await Gestion.partage.actualiser() } }
    }

    private func appeler(_ corps: [String: String]) async throws -> (Int, Reponse) {
        guard let a = Galerie.adresse, let url = URL(string: "\(a)/connexion") else {
            throw NSError(domain: "Acces", code: 1, userInfo: [NSLocalizedDescriptionKey: "La liaison avec le serveur n'est pas réglée dans cette version de l'app."])
        }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        var envoye = corps
        envoye["appareil"] = Self.appareil
        envoye["modele"] = Self.modele
        r.httpBody = try JSONSerialization.data(withJSONObject: envoye)
        let (d, rep) = try await URLSession.shared.data(for: r)
        let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONDecoder().decode(Reponse.self, from: d))
            ?? Reponse(ok: false, nom: nil, identifiant: nil, role: nil, session: nil, erreur: "Réponse illisible du serveur", cle: nil)
        return (code, j)
    }

    /// Connexion ; renvoie un message d'erreur, ou nil si c'est bon.
    func connecter(identifiant: String, code: String) async -> String? {
        do {
            let (s, j) = try await appeler(["identifiant": identifiant, "code": code])
            guard s == 200, j.ok == true, let session = j.session, let id = j.identifiant else {
                return j.erreur ?? "Identifiant ou code incorrect."
            }
            let d = UserDefaults.standard
            d.set(id, forKey: cleId)
            d.set(session, forKey: cleSession)
            d.set(j.nom ?? id, forKey: cleNom)
            d.set(j.role ?? "hotesse", forKey: cleRole)
            nom = j.nom ?? id
            role = j.role ?? "hotesse"
            message = nil
            connecte = true
            recevoir(j.cle)
            return nil
        } catch {
            return "Pas de réseau : la première connexion a besoin d'internet. (\(error.localizedDescription))"
        }
    }

    /// Se déconnecter (avant de confier l'iPhone à quelqu'un d'autre).
    func deconnecter(_ raison: String? = nil) {
        let d = UserDefaults.standard
        d.removeObject(forKey: cleSession)
        d.removeObject(forKey: cleNom)
        d.removeObject(forKey: cleRole)
        connecte = false
        nom = nil
        role = "hotesse"
        message = raison
    }

    private var verification = false

    /// À chaque ouverture : l'accès est-il toujours valable, et de quel type ? Le téléphone montre aussi sa clé :
    /// s'il n'en a pas, ou si elle ne vaut plus rien, le serveur lui en redonne une.
    func verifier() {
        let d = UserDefaults.standard
        guard !verification, connecte, let id = d.string(forKey: cleId), let session = d.string(forKey: cleSession) else { return }
        verification = true   // une seule à la fois : deux demandes ensemble donneraient deux clés, dont une fausse
        Task {
            defer { verification = false }
            guard let res = try? await appeler(["identifiant": id, "session": session, "cle": Galerie.jeton ?? ""]) else { return }
            // Déconnecté ou changé d'accès pendant la demande : cette réponse ne compte plus.
            guard connecte, d.string(forKey: cleSession) == session else { return }
            let (s, j) = res
            if s == 200, j.ok == true {
                if let n = j.nom { nom = n; d.set(n, forKey: cleNom) }
                if let r = j.role { role = r; d.set(r, forKey: cleRole) }
                recevoir(j.cle)
            } else if s == 401 || s == 403 {
                Galerie.oublierJeton()
                deconnecter(j.erreur)
            }
        }
    }

    private var derniereRelance = Date.distantPast

    /// Un envoi a été refusé (clé remplacée ou coupée) : on redemande au serveur, au plus toutes les 30 secondes.
    func cleRefusee() {
        guard Date().timeIntervalSince(derniereRelance) > 30 else { return }
        derniereRelance = Date()
        verifier()
    }

    /// Dernier identifiant utilisé (prérempli).
    var dernierIdentifiant: String { UserDefaults.standard.string(forKey: cleId) ?? "" }
}

/// Écran de connexion (plein écran tant qu'aucun accès n'est donné).
struct ConnexionAppView: View {
    @ObservedObject var acces = Acces.partage
    @State private var identifiant = ""
    @State private var code = ""
    @State private var enCours = false
    @State private var erreur: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Image("Logo360FWI")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 120)
                        .padding(.vertical, 6)
                        .listRowBackground(Color(red: 0.067, green: 0.071, blue: 0.078))
                }
                if let m = acces.message {
                    Text(m).foregroundColor(.orange)
                }
                Section {
                    TextField("Identifiant", text: $identifiant)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Code", text: $code)
                } header: {
                    Text("Connexion")
                } footer: {
                    Text("L'identifiant et le code sont donnés par 360 FWI. Une fois connecté, l'app marche aussi sans réseau.")
                }
                if let e = erreur { Text(e).foregroundColor(.red) }
                Button {
                    Task {
                        enCours = true
                        erreur = await acces.connecter(identifiant: identifiant.trimmingCharacters(in: .whitespaces), code: code)
                        enCours = false
                        if erreur == nil { code = "" }
                    }
                } label: {
                    HStack { if enCours { ProgressView() }; Text("Se connecter").bold() }
                }
                .disabled(enCours || identifiant.isEmpty || code.isEmpty)
            }
            .navigationTitle("360 FWI App")
            .onAppear { if identifiant.isEmpty { identifiant = acces.dernierIdentifiant } }
        }
    }
}

/// Feuille « Mon accès » : qui est connecté, type d'accès, se déconnecter.
struct AccesView: View {
    @Environment(\.dismiss) var fermer
    @ObservedObject var acces = Acces.partage

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("\(acces.nom ?? "") · \(acces.titreRole)", systemImage: acces.complet ? "lock.open.fill" : "person.fill")
                } footer: {
                    Text(acces.complet
                         ? "Administrateur : tu peux tout faire (créer, modifier, supprimer, clôturer, livres d'or, packs, commandes et avis)."
                         : "Hôtesse : choisir l'événement, lancer les séances, voir le cadre et les réglages, montrer ou envoyer le QR au client, clôturer l'événement.")
                }
                Section {
                    Button(role: .destructive) {
                        acces.deconnecter()
                        fermer()
                    } label: {
                        Label("Se déconnecter", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } footer: {
                    Text("Avant de confier cet \(Appareil.nom) à quelqu'un d'autre. Les événements et les vidéos restent sur l'\(Appareil.nom) ; il faudra un identifiant et un code pour rouvrir l'app.")
                }
            }
            .navigationTitle("Mon accès")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { fermer() } } }
        }
    }
}
