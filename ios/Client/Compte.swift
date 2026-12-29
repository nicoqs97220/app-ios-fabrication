import SwiftUI

/// Compte du client de « Mon Photobooth Perso » : créé tout seul dans l'app ou par NicosS sur sa page.
/// NicosS voit tout de son côté (page du PC, 360 FWI App) : durée, événements, problèmes.
@MainActor
final class Compte: ObservableObject {
    static let partage = Compte()

    struct Reponse: Decodable {
        let ok: Bool?; let erreur: String?; let identifiant: String?; let pseudo: String?; let nom: String?; let code: String?; let cle: String?
        let etat: String?; let fin: Double?; let coupe: Bool?; let refuses: [String]?; let reglages: Marque.Reglages?
        struct Tel: Decodable, Equatable { let modele: String; let vu: Double }
        let verrou: Bool?; let max_appareils: Int?; let appareils: [Tel]?; let qr: String?; let avertissement: Bool?; let lien: String?; let coffre: String?
    }
    /// 3e appareil : le serveur prévient avant de bloquer tout le compte.
    struct Avertissement: LocalizedError { let texte: String; var errorDescription: String? { texte } }

    @Published private(set) var identifiant: String?
    /// Nom de connexion affiché : celui choisi par le client, sinon l'identifiant d'origine.
    @Published private(set) var pseudo: String?
    @Published private(set) var code: String?
    @Published private(set) var nom: String?
    @Published private(set) var fin: Date?
    @Published private(set) var coupe = false
    @Published private(set) var deconnecte = false
    /// Compte bloqué : ouvert sur plus de 2 appareils.
    @Published private(set) var verrou = false
    @Published private(set) var appareils: [Reponse.Tel] = []
    @Published private(set) var maxAppareils = 2
    /// Lien du QR code de connexion (vide : désactivé par 360 FWI).
    @Published private(set) var qr = ""
    var texteArret: String { verrou ? "Compte bloqué : ouvert sur plus de \(maxAppareils) appareils. Contacte 360 FWI." : "Accès arrêté : contacte 360 FWI" }
    @Published private(set) var message = Marque.reglages.message
    weak var bibliotheque: Bibliotheque?
    private var enCours = false, aRefaire = false
    private let d = UserDefaults.standard

    private init() {
        identifiant = d.string(forKey: Marque.cleIdentifiant)
        pseudo = d.string(forKey: "client.pseudo"); code = d.string(forKey: "client.code"); nom = d.string(forKey: "client.nom")
        coupe = d.bool(forKey: "client.coupe"); verrou = d.bool(forKey: "client.verrou"); qr = d.string(forKey: "client.qr") ?? ""
        let f = d.double(forKey: "client.fin"); fin = f > 0 ? Date(timeIntervalSince1970: f) : nil
    }

    var inscrit: Bool { identifiant != nil && Galerie.jeton != nil }

    private var appareil: String {
        // Gardé dans le trousseau : supprimer puis réinstaller l'app ne compte pas comme un nouvel appareil.
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "fr.fwi360.monphotobooth.appareil", kSecAttrAccount: "id"]
        var q = base; q[kSecReturnData] = true
        var x: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &x) == errSecSuccess, let t = (x as? Data).flatMap({ String(data: $0, encoding: .utf8) }), t.count == 16 { return t }
        let a = d.string(forKey: "acces.appareil") ?? String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16))
        d.set(a, forKey: "acces.appareil")
        var n = base; n[kSecValueData] = Data(a.utf8); n[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(n as CFDictionary, nil)
        return a
    }

    private func appeler(_ quoi: String, _ corps: [String: Any]) async throws -> Reponse {
        guard let a = Galerie.adresse, let u = URL(string: "\(a)/client/\(quoi)") else { throw ErreurMontage.message("Le serveur n'est pas réglé dans cette version.") }
        var r = URLRequest(url: u, timeoutInterval: 25); r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        var c = corps; c["appareil"] = appareil; c["modele"] = Appareil.nom
        r.httpBody = try JSONSerialization.data(withJSONObject: c)
        let (donnees, rep) = try await URLSession.shared.data(for: r)
        let j = try JSONDecoder().decode(Reponse.self, from: donnees)
        guard j.ok == true else {
            let s = (rep as? HTTPURLResponse)?.statusCode ?? 0
            if s == 401, quoi == "etat" || quoi == "coffre" { deconnecte = true }
            if quoi == "coffre", s == 401 || s == 403 { throw Ferme(texte: j.erreur ?? "Accès arrêté : contacte 360 FWI", reconnecter: s == 401) }
            if j.avertissement == true { throw Avertissement(texte: j.erreur ?? "") }
            throw ErreurMontage.message(j.erreur ?? "Réponse inattendue du serveur.")
        }
        return j
    }

    private func garder(_ j: Reponse, code nouveau: String?) {
        identifiant = j.identifiant; pseudo = j.pseudo ?? j.identifiant; d.set(pseudo, forKey: "client.pseudo"); nom = j.nom; coupe = j.coupe ?? false; deconnecte = false
        verrou = j.verrou ?? false; d.set(verrou, forKey: "client.verrou"); appareils = j.appareils ?? appareils; maxAppareils = j.max_appareils ?? 2
        if let q = j.qr { qr = q; d.set(q, forKey: "client.qr") }
        fin = (j.fin ?? 0) > 0 ? Date(timeIntervalSince1970: j.fin! / 1000) : nil
        d.set(identifiant, forKey: Marque.cleIdentifiant); d.set(nom, forKey: "client.nom")
        d.set(coupe, forKey: "client.coupe"); d.set(fin?.timeIntervalSince1970 ?? 0, forKey: "client.fin")
        if let r = j.reglages, let x = try? JSONEncoder().encode(r) { d.set(x, forKey: "client.reglages"); message = r.message }
        if let nouveau { code = nouveau; d.set(nouveau, forKey: "client.code") }
        if let c = j.cle { Galerie.garderJeton(c) }
        if j.cle != nil { EnvoisEnAttente.partage.relancer(); EvenementsEnLigne.partage.relancer() }
    }

    private func jour(_ d: Date) -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }

    /// Le serveur refuse d'ouvrir l'application : compte coupé, ou téléphone retiré (il faut se reconnecter).
    struct Ferme: Error { let texte: String; let reconnecter: Bool }
    static var version: String { "ios-" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") }
    /// Le serveur vérifie que le compte est en règle (payé, dans la limite des appareils) avant d'ouvrir l'application.
    func verifierAcces() async throws {
        _ = try await appeler("coffre", ["cle": Galerie.jeton ?? "", "version": Self.version])
    }

    func inscrire(nom: String, mail: String, telephone: String, date: Date) async -> String? {
        do {
            let j = try await appeler("inscription", ["nom": nom, "mail": mail, "telephone": telephone, "date_fete": jour(date)])
            garder(j, code: j.code); await synchroniser(); return nil
        } catch { return error.localizedDescription }
    }

    /// Le client choisit son identifiant et son code. 360 FWI voit les nouveaux sur sa page.
    func modifier(identifiant: String, code: String) async -> String? {
        do {
            let j = try await appeler("modifier", ["cle": Galerie.jeton ?? "", "pseudo": identifiant, "code": code])
            garder(j, code: j.code); return nil
        } catch { return error.localizedDescription }
    }

    func connecter(identifiant: String, code: String, continuer: Bool = false) async throws {
        garder(try await appeler("connexion", ["identifiant": identifiant, "code": code, "continuer": continuer]), code: code); await synchroniser()
    }

    /// Connexion avec le QR code donné par 360 FWI.
    func connecter(qr: String, continuer: Bool = false) async throws {
        let j = try await appeler("connexion", ["qr": qr, "continuer": continuer])
        garder(j, code: j.code); await synchroniser()
    }

    /// Le code du QR : lien de la page, lien de l'app, ou le code seul.
    static func codeQR(_ t: String) -> String? {
        let c = t.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: CharacterSet(charactersIn: "#/")).last ?? ""
        return c.range(of: "^[a-z0-9]{6}\\.[a-z0-9]{24}$", options: .regularExpression) == nil ? nil : c
    }

    func ecrire(_ t: String) async -> String? {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        do { _ = try await appeler("message", ["cle": Galerie.jeton ?? "", "texte": t, "version": v]); return nil } catch { return error.localizedDescription }
    }

    /// Nombre de démos faites sur cet appareil.
    static let demosMax = 20
    var demos: Int { d.integer(forKey: "client.demos") }
    func demoFaite() { d.set(demos + 1, forKey: "client.demos") }
    /// Met la photo de démo en ligne 24 h et renvoie son lien pour le QR code.
    func lienDemo(_ image: Data) async -> String? {
        guard inscrit else { return nil }
        return try? await appeler("demo", ["cle": Galerie.jeton ?? "", "image": image.base64EncodedString()]).lien
    }

    func supprimer() async -> String? {
        do {
            _ = try await appeler("supprimer", ["cle": Galerie.jeton ?? ""])
            for k in [Marque.cleIdentifiant, "client.pseudo", "client.nom", "client.code", "client.fin", "client.coupe", "client.verrou", "client.qr"] { d.removeObject(forKey: k) }
            Galerie.oublierJeton(); identifiant = nil; pseudo = nil; code = nil; nom = nil; fin = nil; coupe = false; verrou = false; qr = ""; appareils = []
            return nil
        } catch { return error.localizedDescription }
    }

    /// Un problème vu par l'app part à 360 FWI avec le prochain état (gardé si le réseau manque).
    func signaler(_ t: String) {
        var l = d.stringArray(forKey: "client.problemes") ?? []
        if !l.contains(t) { l.append(t); d.set(Array(l.suffix(10)), forKey: "client.problemes") }
    }

    /// Achats, événements, envois en attente et problèmes vont au serveur ; la fin de l'accès en revient.
    func synchroniser() async {
        guard inscrit else { return }
        if enCours { aRefaire = true; return }
        enCours = true
        defer { enCours = false; if aRefaire { aRefaire = false; Task { await synchroniser() } } }
        let attente = EnvoisEnAttente.partage.videosNonEnvoyees()
        if let v = attente.compactMap({ try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate }).min(), v < Date().addingTimeInterval(-3600), EnvoisEnAttente.partage.reseau {
            signaler("\(attente.count) photo(s) pas encore en ligne depuis plus d'une heure")
        }
        let fetes: [[String: Any]] = (bibliotheque?.evenements ?? []).compactMap { e in
            guard let r = e.reglages.reference else { return nil }
            return ["ref": r, "nom": e.reglages.nom, "date": e.reglages.date ?? "", "photos": CompteurPhotos.utilisees(e.dossier), "forfait": e.reglages.forfaitPhotos ?? 0]
        }
        let problemes = d.stringArray(forKey: "client.problemes") ?? []
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        do {
            let j = try await appeler("etat", ["cle": Galerie.jeton ?? "", "version": version, "attente": attente.count, "fetes": fetes, "problemes": problemes,
                                               "achats": Passes.partage.signatures.map { ["jws": $0.jws, "demarre": $0.demarre] as [String: Any] }])
            garder(j, code: nil)
            let restants = (d.stringArray(forKey: "client.problemes") ?? []).filter { !problemes.contains($0) }
            d.set(restants, forKey: "client.problemes")
            if let r = j.refuses?.first { Passes.partage.message = r }
        } catch {}   // sans réseau : l'accès gardé sur le téléphone continue
    }
}

/// Premier lancement : créer son compte, ou retrouver le sien.
struct InscriptionView: View {
    @ObservedObject var compte = Compte.partage
    @Environment(\.dismiss) var fermer
    /// QR reçu en ouvrant l'app depuis l'appareil photo.
    var qrRecu: String?
    var termine: () -> Void = {}
    @State private var mode = Mode.nouveau
    @State private var qr: String?
    @State private var avertissement: String?
    enum Mode { case nouveau, compte, code }
    @State private var nom = ""
    @State private var mail = ""
    @State private var telephone = ""
    @State private var date = Date()
    @State private var identifiant = ""
    @State private var code = ""
    @State private var erreur: String?
    @State private var envoi = false
    @State private var fiche = false

    var body: some View {
        Form {
            if fiche {
                Section {
                    LabeledContent("Référence") { Text("MPP-" + (compte.identifiant ?? "").uppercased()).font(.title3.monospaced().bold()).textSelection(.enabled) }
                    LabeledContent("Identifiant") { Text(compte.pseudo ?? "").font(.title3.monospaced().bold()).textSelection(.enabled) }
                    LabeledContent("Mot de passe") { Text(compte.code ?? "").font(.title3.monospaced().bold()).textSelection(.enabled) }
                } header: { Text("Ton compte est prêt") } footer: { Text("Note-les ou fais une capture d'écran : ils servent à ouvrir ton photobooth sur un autre appareil. Tu les retrouves dans « Mon compte ».") }
                Section { AvisAppareils(nombre: compte.maxAppareils) }
                Button("Continuer") { fermer(); termine() }.font(.headline)
            } else {
                Picker("", selection: $mode) { Text("Nouveau").tag(Mode.nouveau); Text("J'ai un compte").tag(Mode.compte); Text("QR code").tag(Mode.code) }.pickerStyle(.segmented)
                if mode == .code {
                    Section { LecteurQR { qr = $0 } } footer: { Text("Le QR code donné par 360 FWI, ou celui de « Mon compte » sur ton autre appareil. S'il est sur ce téléphone, choisis son image.") }
                    if qr != nil { Label("QR code lu", systemImage: "checkmark.circle.fill").foregroundColor(.green) }
                    Section { AvisAppareils(nombre: 2) }
                } else if mode == .compte {
                    Section { AvisAppareils(nombre: 2) }
                    Section { TextField("Identifiant", text: $identifiant).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Mot de passe", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled() }
                } else {
                    Section {
                        TextField("Ton nom", text: $nom).textContentType(.name)
                        TextField("Ton mail", text: $mail).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Ton téléphone (facultatif)", text: $telephone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                        DatePicker("Date de ton événement", selection: $date, displayedComponents: .date)
                    } footer: { Text("Ces informations vont à 360 FWI, seulement pour gérer ton accès et t'aider. Tu peux supprimer ton compte à tout moment dans « Mon compte ».") }
                }
                if let erreur { Text(erreur).foregroundColor(.red) }
                Button { valider() } label: { HStack { if envoi { ProgressView() }; Text(mode == .nouveau ? "Créer mon compte" : "Me connecter").font(.headline) } }
                .disabled(envoi || (mode == .code ? qr == nil : mode == .compte ? identifiant.isEmpty || code.isEmpty : nom.isEmpty || mail.isEmpty))
            }
        }
        .modifier(FondLogo())
        .navigationTitle(fiche ? "Bienvenue" : "Mon compte")
        .interactiveDismissDisabled(fiche)
        .onAppear { if let q = qrRecu { qr = q; mode = .code } }
        .alert("Déjà 2 appareils", isPresented: Binding(get: { avertissement != nil }, set: { if !$0 { avertissement = nil } })) {
            Button("Annuler", role: .cancel) {}
            Button("Continuer et tout bloquer", role: .destructive) { valider(continuer: true) }
        } message: { Text(avertissement ?? "") }
    }

    private func valider(continuer: Bool = false) {
        envoi = true; erreur = nil
        Task {
            do {
                switch mode {
                case .code: try await compte.connecter(qr: qr ?? "", continuer: continuer)
                case .compte: try await compte.connecter(identifiant: identifiant.trimmingCharacters(in: .whitespaces), code: code.trimmingCharacters(in: .whitespaces), continuer: continuer)
                case .nouveau: erreur = await compte.inscrire(nom: nom, mail: mail.trimmingCharacters(in: .whitespaces), telephone: telephone, date: date)
                }
                if erreur == nil { if mode == .nouveau { fiche = true } else { fermer(); termine() } }
            } catch let a as Compte.Avertissement { avertissement = a.texte } catch { erreur = error.localizedDescription }
            envoi = false
        }
    }
}

struct CompteView: View {
    @ObservedObject var compte = Compte.partage
    @Environment(\.dismiss) var fermer
    @State private var suppression = false
    @State private var nouvelId = ""
    @State private var nouveauCode = ""
    @State private var envoi = false
    @State private var fait = false
    @State private var erreur: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Référence") { Text("MPP-" + (compte.identifiant ?? "").uppercased()).font(.body.monospaced().bold()).textSelection(.enabled) }
                LabeledContent("Nom", value: compte.nom ?? "")
                LabeledContent("Identifiant") { Text(compte.pseudo ?? "").font(.body.monospaced()).textSelection(.enabled) }
                LabeledContent("Mot de passe") { Text(compte.code ?? "").font(.body.monospaced()).textSelection(.enabled) }
            } footer: { Text("Pour ouvrir ton photobooth sur un autre iPhone ou iPad.") }
            Section {
                if let i = compte.qr.isEmpty ? nil : Galerie.qr(compte.qr) {
                    Image(uiImage: i).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 220).padding(10).background(Color.white).cornerRadius(12).frame(maxWidth: .infinity)
                        .accessibilityLabel("QR code de connexion")
                } else { Text(compte.verrou ? compte.texteArret : "Il s'affiche ici dès que tu as Internet.").foregroundColor(.secondary) }
                ForEach(Array(compte.appareils.enumerated()), id: \.offset) { _, t in
                    LabeledContent(t.modele, value: "vu le " + Date(timeIntervalSince1970: t.vu / 1000).formatted(date: .abbreviated, time: .shortened))
                }
                AvisAppareils(nombre: compte.maxAppareils)
            } header: { Text("Mon QR code · \(compte.appareils.count) appareil\(compte.appareils.count > 1 ? "s" : "") sur \(compte.maxAppareils)") } footer: { Text("Scanne-le avec ton 2e appareil, dans « Mon compte », « QR code ». Ne le donne à personne. Tu changes de téléphone ? Demande un nouveau QR code à 360 FWI.") }
            Section {
                NavigationLink { ContactView() } label: { LigneLegende("Contact et assistance", "lifepreserver", "Écris-nous si quelque chose ne va pas.") }
                if let l = Marque.reglages.avis_ios, let u = URL(string: l), u.scheme == "https" {
                    Link(destination: u) { LigneLegende("Noter l'application", "star", "Ton avis sur l'App Store nous aide beaucoup.") }
                }
            }
            Section {
                TextField("Mon identifiant", text: $nouvelId).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Mon mot de passe (6 caractères ou plus)", text: $nouveauCode).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    envoi = true; fait = false
                    Task {
                        erreur = await compte.modifier(identifiant: nouvelId.trimmingCharacters(in: .whitespaces), code: nouveauCode.trimmingCharacters(in: .whitespaces))
                        envoi = false; fait = erreur == nil
                        if fait { nouvelId = ""; nouveauCode = "" }
                    }
                } label: { HStack { if envoi { ProgressView() }; Text("Enregistrer") } }
                .disabled(envoi || (nouvelId.isEmpty && nouveauCode.isEmpty))
                if fait { Label("Enregistré", systemImage: "checkmark.circle.fill").foregroundColor(.green) }
            } header: { Text("Choisir mon identifiant et mon mot de passe") } footer: { Text("Laisse vide ce que tu ne veux pas changer. 360 FWI les voit aussi, pour pouvoir t'aider : n'utilise pas un mot de passe qui te sert ailleurs.") }
            if let erreur { Text(erreur).foregroundColor(.red) }
            Section { Button("Supprimer mon compte", role: .destructive) { suppression = true } } footer: { Text("Mon Photobooth Perso, by 360 FWI") }
        }
        .modifier(FondLogo())
        .navigationTitle("Mon compte")
        .confirmationDialog("Supprimer ton compte ?", isPresented: $suppression, titleVisibility: .visible) {
            Button("Oui, supprimer", role: .destructive) { Task { erreur = await compte.supprimer(); if erreur == nil { fermer() } } }
            Button("Non", role: .cancel) {}
        } message: { Text("Tes coordonnées et ton accès sont effacés, même s'il te reste du temps. Les photos restent sur cet appareil.") }
    }
}
