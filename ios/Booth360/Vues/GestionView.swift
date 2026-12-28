import SwiftUI
import UIKit

// Écrans « comme sur le PC » : tous les livres d'or, packs wedding planners, commandes et avis.
// Partout : envoyer le QR code (image) ou le lien, par WhatsApp, SMS, mail… (feuille de partage iOS).

/// Feuille de partage iOS avec plusieurs éléments (image du QR + texte avec le lien).
struct FeuillePartage: UIViewControllerRepresentable {
    let elements: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: elements, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ElementsPartage: Identifiable {
    let id = UUID()
    let elements: [Any]
}

/// QR code avec son titre écrit en dessous (image à envoyer au client).
enum ImageQR {
    static func elements(_ img: UIImage?, _ texte: String) -> [Any] {
        var a: [Any] = []
        if let img { a.append(img) }
        a.append(texte)
        return a
    }

    static func carte(lien: String, titre: String, sousTitre: String) -> UIImage? {
        guard let qr = Galerie.qr(lien) else { return nil }
        let l: CGFloat = 1080, marge: CGFloat = 90
        let taille = CGSize(width: l, height: l + 260)
        let r = UIGraphicsImageRenderer(size: taille)
        return r.image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: taille))
            let c = ctx.cgContext
            c.interpolationQuality = .none
            qr.draw(in: CGRect(x: marge, y: marge, width: l - 2 * marge, height: l - 2 * marge))
            let p = NSMutableParagraphStyle(); p.alignment = .center
            (titre as NSString).draw(in: CGRect(x: 40, y: l - 10, width: l - 80, height: 90),
                                     withAttributes: [.font: UIFont.boldSystemFont(ofSize: 52), .foregroundColor: UIColor.black, .paragraphStyle: p])
            (sousTitre as NSString).draw(in: CGRect(x: 40, y: l + 90, width: l - 80, height: 120),
                                         withAttributes: [.font: UIFont.systemFont(ofSize: 34), .foregroundColor: UIColor.darkGray, .paragraphStyle: p])
        }
    }
}

/// Bloc réutilisable : QR affiché + « Envoyer le QR code » + « Envoyer le lien » + « Copier ».
struct BlocQREtLien: View {
    let titre: String
    let lien: String
    let message: String
    @State private var partage: ElementsPartage?
    @State private var copie = false

    var body: some View {
        VStack(spacing: 12) {
            if let img = Galerie.qr(lien) {
                Image(uiImage: img)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 240)
                    .padding(8)
                    .background(Color.white)
                    .cornerRadius(8)
            }
            Text(lien).font(.caption.monospaced()).foregroundColor(.secondary).textSelection(.enabled)
                .multilineTextAlignment(.center)
            HStack {
                Button {
                    let img = ImageQR.carte(lien: lien, titre: titre, sousTitre: "Scannez avec l'appareil photo")
                    partage = ElementsPartage(elements: ImageQR.elements(img, "\(message)\n\(lien)"))
                } label: { Label("Envoyer le QR code", systemImage: "qrcode") }
                .buttonStyle(.borderedProminent)
                Button {
                    partage = ElementsPartage(elements: ["\(message)\n\(lien)"])
                } label: { Label("Envoyer le lien", systemImage: "link") }
                .buttonStyle(.bordered)
            }
            Button {
                UIPasteboard.general.string = lien
                copie = true
            } label: { Label(copie ? "Lien copié" : "Copier le lien", systemImage: copie ? "checkmark" : "doc.on.doc") }
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .sheet(item: $partage) { p in FeuillePartage(elements: p.elements) }
    }
}

private let formatDate: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR"); f.dateFormat = "dd/MM/yyyy HH:mm"
    f.timeZone = TimeZone(identifier: "America/Martinique"); return f
}()

// MARK: - Tous les livres d'or

struct LivresView: View {
    @ObservedObject var gestion = Gestion.partage
    @State private var recherche = ""
    @State private var nouveau = false

    private var liste: [Gestion.Livre] {
        let q = recherche.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return gestion.livres }
        return gestion.livres.filter { "\($0.nomAffiche) \($0.ev)".lowercased().contains(q) }
    }

    var body: some View {
        List {
            if let e = gestion.erreur { Text(e).font(.footnote).foregroundColor(.orange) }
            if gestion.livres.isEmpty {
                Text(gestion.chargement ? "Chargement…" : "Aucun livre d'or pour l'instant.").foregroundColor(.secondary)
            }
            ForEach(liste) { l in
                NavigationLink { LivreDetailView(livre: l) } label: { LigneLivre(livre: l) }
            }
        }
        .navigationTitle("Livres d'or")
        .searchable(text: $recherche, prompt: "Nom, référence…")
        .refreshable { await gestion.actualiser() }
        .task { await gestion.actualiser() }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { nouveau = true } label: { Label("Nouveau livre d'or", systemImage: "plus.circle.fill") }
            }
        }
        .sheet(isPresented: $nouveau) { NouveauLivreView() }
    }
}

struct LigneLivre: View {
    let livre: Gestion.Livre
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(livre.nomAffiche).font(.headline)
            Text(livre.ev).font(.caption.monospaced()).foregroundColor(.secondary)
            Text(livre.utilise ? "\(livre.messages ?? 0) message\((livre.messages ?? 0) > 1 ? "s" : "")" : "Pas encore utilisé")
                .font(.subheadline).foregroundColor(livre.utilise ? .green : .secondary)
        }
    }
}

struct LivreDetailView: View {
    let livre: Gestion.Livre
    var body: some View {
        List {
            Section {
                Text(livre.nomAffiche).font(.title3.bold())
                Text("Référence \(livre.ev)").font(.caption.monospaced()).foregroundColor(.secondary)
                Text(livre.utilise ? "\(livre.messages ?? 0) message(s)" + (livre.dernierMessage.map { " · dernier le \(formatDate.string(from: $0))" } ?? "")
                                   : "Pas encore utilisé : la durée commence au premier message.")
                    .font(.subheadline)
            }
            Section {
                BlocQREtLien(titre: livre.nomAffiche, lien: livre.invites,
                             message: "Laissez un message audio ou vidéo pour \(livre.nomAffiche) : scannez le QR code ou ouvrez ce lien.")
            } header: { Text("Pour les invités (QR du livre d'or)") }
            Section {
                BlocQREtLien(titre: "\(livre.nomAffiche) · page privée", lien: livre.maries,
                             message: "Votre page privée du livre d'or 360 FWI : réécoutez les messages, changez le titre de la page et téléchargez tout. Gardez ce lien pour vous.")
            } header: { Text("Pour les mariés (lien privé)") } footer: {
                Text("Avec ce lien, ils réécoutent les messages et peuvent changer le titre de leur page. La référence \(livre.ev) ne change jamais.")
            }
        }
        .navigationTitle(livre.ev)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NouveauLivreView: View {
    @Environment(\.dismiss) var fermer
    @ObservedObject var gestion = Gestion.partage
    @State private var titre = ""
    @State private var formule: Gestion.Formule = .premium
    @State private var video = true
    @State private var galerieInvites = true
    @State private var enCours = false
    @State private var erreur: String?
    @State private var cree: Gestion.Livre?

    var body: some View {
        NavigationStack {
            Form {
                if let l = cree {
                    Section("Livre d'or créé") {
                        Text(l.nomAffiche).font(.headline)
                        Text(l.ev).font(.caption.monospaced()).foregroundColor(.secondary)
                    }
                    Section("Pour les invités") {
                        BlocQREtLien(titre: l.nomAffiche, lien: l.invites,
                                     message: "Laissez un message audio ou vidéo pour \(l.nomAffiche) : scannez le QR code ou ouvrez ce lien.")
                    }
                    Section("Pour les mariés (lien privé)") {
                        BlocQREtLien(titre: "\(l.nomAffiche) · page privée", lien: l.maries,
                                     message: "Votre page privée du livre d'or 360 FWI : réécoutez les messages, changez le titre de la page et téléchargez tout.")
                    }
                } else {
                    Section {
                        TextField("Titre de la page (ex. Laura & Kévin)", text: $titre)
                    } footer: { Text("Les mariés pourront le changer eux-mêmes avec leur lien privé.") }
                    Section("Formule") {
                        Picker("Formule", selection: $formule) {
                            ForEach(Gestion.Formule.allCases) { f in Text("\(f.titre) · \(f.mois) mois · \(f.prixUnite) €").tag(f) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .onChange(of: formule) { f in galerieInvites = (f == .premium) }
                    }
                    Section {
                        Toggle("Messages vidéo autorisés", isOn: $video)
                        Toggle("Les invités peuvent écouter les messages des autres", isOn: $galerieInvites)
                    }
                    if let e = erreur { Text(e).foregroundColor(.red) }
                    Button {
                        Task { await creer() }
                    } label: {
                        HStack { if enCours { ProgressView() }; Text(enCours ? "Création…" : "Créer le livre d'or").bold() }
                    }
                    .disabled(enCours || titre.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle(cree == nil ? "Nouveau livre d'or" : "C'est prêt")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(cree == nil ? "Annuler" : "Fermer") { fermer() } } }
        }
    }

    func creer() async {
        enCours = true; erreur = nil
        defer { enCours = false }
        do {
            let ref = try await gestion.creerLivre(titre: titre.trimmingCharacters(in: .whitespaces), formule: formule, video: video, galerieInvites: galerieInvites)
            cree = gestion.livres.first { $0.ev == ref }
            if cree == nil { erreur = "Créé (\(ref)), mais la liste n'a pas pu être relue : tire la liste vers le bas." }
        } catch {
            erreur = error.localizedDescription
        }
    }
}

// MARK: - Packs wedding planners

struct PacksView: View {
    @ObservedObject var gestion = Gestion.partage
    @State private var nouveau = false
    var body: some View {
        List {
            if let e = gestion.erreur { Text(e).font(.footnote).foregroundColor(.orange) }
            if gestion.packs.isEmpty {
                Text(gestion.chargement ? "Chargement…" : "Aucun pack pour l'instant.").foregroundColor(.secondary)
            }
            ForEach(gestion.packs) { p in
                NavigationLink { PackDetailView(pack: p) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.societe?.isEmpty == false ? "\(p.nom) · \(p.societe!)" : p.nom).font(.headline)
                        let f = Gestion.Formule(rawValue: p.formule) ?? .premium
                        Text("\(p.nombre) livres d'or · \(f.titre)\(p.prix.map { " · \($0)" } ?? "")").font(.subheadline).foregroundColor(.secondary)
                        let utilises = p.evenements.filter { r in gestion.livres.first { $0.ev == r }?.utilise == true }.count
                        Text("\(utilises) / \(p.evenements.count) utilisés").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Packs wedding planners")
        .refreshable { await gestion.actualiser() }
        .task { await gestion.actualiser() }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { nouveau = true } label: { Label("Nouveau pack", systemImage: "plus.circle.fill") }
            }
        }
        .sheet(isPresented: $nouveau) { NouveauPackView() }
    }
}

struct PackDetailView: View {
    let pack: Gestion.Pack
    @ObservedObject var gestion = Gestion.partage
    @State private var partage: ElementsPartage?

    var body: some View {
        List {
            Section {
                Text(pack.nom).font(.title3.bold())
                if let s = pack.societe, !s.isEmpty { Text(s) }
                if let t = pack.telephone, !t.isEmpty { Text("Tél. \(t)") }
                if let m = pack.email, !m.isEmpty { Text(m) }
                let f = Gestion.Formule(rawValue: pack.formule) ?? .premium
                Text("\(pack.nombre) livres d'or · \(f.titre) (\(f.mois) mois)\(pack.prix.map { " · \($0)" } ?? "")").foregroundColor(.secondary)
            }
            if let lien = pack.lien {
                Section {
                    Button {
                        partage = ElementsPartage(elements: [Gestion.messagePack(pack)])
                    } label: { Label("Envoyer la fiche au wedding planner", systemImage: "paperplane.fill") }
                    BlocQREtLien(titre: "Pack \(pack.nom)", lien: lien, message: "Votre fiche pack livres d'or 360 FWI :")
                } header: { Text("Fiche du pack (tous les QR + mode d'emploi)") }
            }
            Section("Les \(pack.evenements.count) livres d'or du pack") {
                ForEach(Array(pack.evenements.enumerated()), id: \.offset) { i, ref in
                    if let l = gestion.livres.first(where: { $0.ev == ref }) {
                        NavigationLink { LivreDetailView(livre: l) } label: {
                            VStack(alignment: .leading) {
                                Text("QR \(i + 1) · \(pack.attributions?[ref] ?? l.nomAffiche)").font(.headline)
                                Text(l.utilise ? "\(l.messages ?? 0) message(s)" : "Pas encore utilisé").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    } else {
                        Text("QR \(i + 1) · \(ref)").foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Pack")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $partage) { p in FeuillePartage(elements: p.elements) }
    }
}

struct NouveauPackView: View {
    @Environment(\.dismiss) var fermer
    @ObservedObject var gestion = Gestion.partage
    @State private var nom = ""
    @State private var societe = ""
    @State private var telephone = ""
    @State private var email = ""
    @State private var note = ""
    @State private var formule: Gestion.Formule = .premium
    @State private var nombre = 10
    @State private var video = true
    @State private var enCours = false
    @State private var etape = ""
    @State private var erreur: String?
    @State private var cree: Gestion.Pack?

    var body: some View {
        NavigationStack {
            Form {
                if let p = cree {
                    Section("Pack créé : \(p.nombre) QR codes") {
                        NavigationLink { PackDetailView(pack: p) } label: { Text("Voir le pack et ses QR codes") }
                    }
                    Section("Envoyer au wedding planner") {
                        BlocQREtLien(titre: "Pack \(p.nom)", lien: p.lien ?? "", message: Gestion.messagePack(p).replacingOccurrences(of: p.lien ?? "", with: ""))
                    }
                } else {
                    Section("Wedding planner") {
                        TextField("Nom", text: $nom)
                        TextField("Société (facultatif)", text: $societe)
                        TextField("Téléphone", text: $telephone).keyboardType(.phonePad)
                        TextField("E-mail", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        TextField("Note (facultatif)", text: $note)
                    }
                    Section("Formule") {
                        Picker("Formule", selection: $formule) {
                            ForEach(Gestion.Formule.allCases) { f in Text("\(f.titre) · \(f.mois) mois").tag(f) }
                        }
                        Picker("Nombre de livres d'or", selection: $nombre) {
                            ForEach([5, 10, 20], id: \.self) { n in Text("\(n)").tag(n) }
                        }
                        .pickerStyle(.segmented)
                        Toggle("Messages vidéo autorisés", isOn: $video)
                        Text("Prix du pack : \(formule.prixPack(nombre)) € (\(String(format: "%.2f", Double(formule.prixPack(nombre)) / Double(nombre)).replacingOccurrences(of: ".", with: ",")) € par QR)")
                            .bold()
                    }
                    if let e = erreur { Text(e).foregroundColor(.red) }
                    Button {
                        Task { await creer() }
                    } label: {
                        HStack { if enCours { ProgressView() }; Text(enCours ? etape : "Créer le pack").bold() }
                    }
                    .disabled(enCours || nom.isEmpty || telephone.isEmpty || email.isEmpty)
                }
            }
            .navigationTitle(cree == nil ? "Nouveau pack" : "C'est prêt")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(cree == nil ? "Annuler" : "Fermer") { fermer() } } }
        }
    }

    func creer() async {
        guard email.contains("@"), email.contains(".") else { erreur = "L'adresse e-mail ne semble pas complète."; return }
        enCours = true; erreur = nil
        defer { enCours = false }
        do {
            cree = try await gestion.creerPack(nom: nom.trimmingCharacters(in: .whitespaces), societe: societe.trimmingCharacters(in: .whitespaces),
                                               telephone: telephone, email: email.trimmingCharacters(in: .whitespaces), note: note,
                                               formule: formule, nombre: nombre, video: video) { i in
                Task { @MainActor in etape = "Création du QR \(i) / \(nombre)…" }
            }
        } catch {
            erreur = error.localizedDescription
        }
    }
}

// MARK: - Commandes du site et avis clients

struct CommandesAvisView: View {
    @ObservedObject var gestion = Gestion.partage
    var body: some View {
        List {
            if let e = gestion.erreur { Text(e).font(.footnote).foregroundColor(.orange) }
            Section("Commandes du site (\(gestion.commandes.count))") {
                if gestion.commandes.isEmpty { Text("Aucune commande pour l'instant.").foregroundColor(.secondary) }
                ForEach(gestion.commandes) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.client.nom ?? "Client").font(.headline)
                        if let t = c.client.telephone, !t.isEmpty {
                            Link("Tél. \(t)", destination: URL(string: "tel:\(t.filter { $0.isNumber || $0 == "+" })") ?? URL(string: "tel:")!)
                        }
                        if let m = c.client.email, !m.isEmpty { Text(m).font(.subheadline) }
                        Text([c.recueLe.map { "reçue le \(formatDate.string(from: $0))" },
                              c.via == "wa" ? "via WhatsApp" : c.via == "mail" ? "via e-mail" : nil,
                              c.client.date.map { "événement le \($0)" }, c.client.lieu].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundColor(.secondary)
                        ForEach(Array(c.lignes.enumerated()), id: \.offset) { _, l in
                            Text("\(l.quantite ?? 1) × \(l.prestation ?? "") \(l.forfait ?? "") \(l.prix ?? "")").font(.subheadline)
                        }
                        if let t = c.total_estime, !t.isEmpty { Text("Total estimé : \(t)").bold() }
                        if let m = c.message, !m.isEmpty { Text("« \(m) »").font(.subheadline).italic() }
                    }
                }
            }
            Section("Avis clients (\(gestion.avis.count))") {
                if gestion.avis.isEmpty { Text("Aucun avis pour l'instant.").foregroundColor(.secondary) }
                ForEach(gestion.avis) { a in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(repeating: "★", count: a.note) + String(repeating: "☆", count: max(0, 5 - a.note)) + "  \(a.nom ?? "")").font(.headline)
                        if let t = a.texte, !t.isEmpty { Text(t).font(.subheadline) }
                        Text([a.le.map { formatDate.string(from: $0) }, (a.accord_site ?? false) ? "accord pour le site" : "pas d'accord pour le site"]
                                .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Commandes et avis")
        .refreshable { await gestion.actualiser() }
        .task { await gestion.actualiser() }
    }
}

// MARK: - Envoyer le QR / le lien de la galerie d'un événement

struct MenuEnvoiGalerie: View {
    let reference: String
    let nom: String
    @Binding var partage: ElementsPartage?
    var body: some View {
        if let lien = Gestion.lienGalerie(reference) {
            Button {
                let img = ImageQR.carte(lien: lien, titre: nom, sousTitre: "Vos photos, vidéos et livre d'or")
                partage = ElementsPartage(elements: ImageQR.elements(img, "Votre galerie 360 FWI « \(nom) » : \(lien)"))
            } label: { Label("Envoyer le QR code de la galerie", systemImage: "qrcode") }
            Button {
                partage = ElementsPartage(elements: ["Votre galerie 360 FWI « \(nom) » : \(lien)"])
            } label: { Label("Envoyer le lien de la galerie", systemImage: "link") }
            Button {
                UIPasteboard.general.string = lien
            } label: { Label("Copier le lien de la galerie", systemImage: "doc.on.doc") }
        }
    }
}
