import SwiftUI
import UniformTypeIdentifiers

struct AccueilView: View {
    @EnvironmentObject var bibliotheque: Bibliotheque
    @EnvironmentObject var ble: GoProBLE
    @EnvironmentObject var wifi: GoProWiFi

    @State var nouvelEvenement = false
    @State var connexion = false
    @State var message: String?
    @State var aSupprimer: EvenementLocal?
    @ObservedObject var enLigne = EvenementsEnLigne.partage
    @State var choixEnLigne: EvenementsEnLigne.Resume?
    @State var formulaire: FormulaireOuvert?
    @State var telechargement: String?
    @ObservedObject var gestion = Gestion.partage
    #if !CLIENT
    @ObservedObject var clients = ClientsPerso.partage
    #endif
    @State var partage: ElementsPartage?
    @State var nouveauLivre = false
    @ObservedObject var acces = Acces.partage
    @State var accesOuvert = false

    /// Événements en ligne qui ne sont pas sur cet iPhone (faits sur un autre iPhone ou sur le PC).
    private var autres: [EvenementsEnLigne.Resume] {
        let ici = Set(bibliotheque.evenements.compactMap { $0.reglages.reference })
        return enLigne.liste.filter { !ici.contains($0.reference) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // Logo officiel 360 FWI (pack de 2021, fichier d'origine, non redessiné).
                    Image("Logo360FWI")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 150)
                        .padding(.vertical, 6)
                        .listRowBackground(Color(red: 0.067, green: 0.071, blue: 0.078))
                }
                Section {
                    Button {
                        connexion = true
                    } label: {
                        EtatGoProLigne()
                    }
                    Text(ExpirationApp.texteBandeau)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                if acces.complet {
                #if !CLIENT
                Section {
                    NavigationLink { ClientsView() } label: {
                        HStack {
                            Label("Mon Photobooth Perso : clients (\(clients.liste.count))", systemImage: "person.2")
                            let n = clients.liste.filter { $0.problemes > 0 }.count
                            if n > 0 { Spacer(); Text("\(n)").font(.caption.bold()).padding(6).background(Circle().fill(.red)).foregroundColor(.white) }
                        }
                    }
                }
                #endif
                Section {
                    NavigationLink { LivresView() } label: {
                        Label("Tous les livres d'or (\(gestion.livres.count))", systemImage: "book.closed")
                    }
                    NavigationLink { PacksView() } label: {
                        Label("Packs wedding planners (\(gestion.packs.count))", systemImage: "shippingbox")
                    }
                    NavigationLink { CommandesAvisView() } label: {
                        Label("Commandes et avis (\(gestion.commandes.count) · \(gestion.avis.count))", systemImage: "tray.full")
                    }
                } header: {
                    Text("Gestion (comme sur le PC)")
                } footer: {
                    Text("QR codes et liens à envoyer, création de livres d'or et de packs : tout est en ligne, sur tous tes iPhones et sur le PC.")
                }
                }

                Section("Événements") {
                    if bibliotheque.evenements.isEmpty {
                        Text(acces.complet ? "Aucun événement. Crée-en un avec +, ou importe le dossier préparé sur le PC." : "Aucun événement sur cet \(Appareil.nom). Touche un événement plus bas pour le reprendre ici.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(bibliotheque.evenements) { e in
                        NavigationLink {
                            EvenementView(depart: e)
                        } label: {
                            LigneEvenement(evenement: e, nombreVideos: bibliotheque.sorties(de: e).count, clos: Cloture.info(e.dossier) != nil)
                        }
                        .contextMenu {
                            MenuEnvoiGalerie(reference: e.reglages.galerieId ?? e.reglages.reference ?? "", nom: e.reglages.nom, partage: $partage)
                        }
                        .swipeActions {
                            if acces.complet {
                                Button(role: .destructive) {
                                    aSupprimer = e
                                } label: {
                                    Label("Supprimer", systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                Section {
                    if autres.isEmpty {
                        Text(enLigne.chargement ? "Recherche de tes autres événements…" : "Aucun autre événement en ligne.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(autres) { r in
                        Button {
                            choixEnLigne = r
                        } label: {
                            LigneEnLigne(resume: r)
                        }
                        .contextMenu {
                            MenuEnvoiGalerie(reference: r.reference, nom: r.nom ?? r.reference, partage: $partage)
                        }
                    }
                    if let e = enLigne.erreur {
                        Text(e).font(.footnote).foregroundColor(.orange)
                    }
                } header: {
                    Text("Autres événements (autres iPhones, PC)")
                } footer: {
                    Text(acces.complet ? "Touche un événement pour le dupliquer ou pour le reprendre sur cet \(Appareil.nom). Appui long : envoyer le QR code ou le lien de sa galerie."
                                       : "Touche un événement pour le reprendre sur cet \(Appareil.nom). Appui long : envoyer le QR code ou le lien de sa galerie.")
                }

                if !bibliotheque.problemes.isEmpty {
                    Section("À corriger") {
                        ForEach(bibliotheque.problemes, id: \.self) { p in
                            Text(p).font(.footnote).foregroundColor(.orange)
                        }
                    }
                }

                Section {
                    Text("Événement préparé sur le PC : envoie le fichier .booth360.json sur l'\(Appareil.nom) (WhatsApp, mail, Drive…), enregistre-le dans Fichiers, puis touche + › Importer un événement.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("360 FWI App")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        accesOuvert = true
                    } label: {
                        Label(acces.titreRole, systemImage: acces.complet ? "lock.open.fill" : "person.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.footnote)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        if acces.complet {
                            Button {
                                nouvelEvenement = true
                            } label: {
                                Label("Nouvel événement", systemImage: "plus")
                            }
                            Button {
                                nouveauLivre = true
                            } label: {
                                Label("Nouveau livre d'or", systemImage: "book.closed")
                            }
                        }
                        Button {
                            OuvrirFichiers.choisir(types: [.folder, .json], copie: false) { importerChoix($0) }
                        } label: {
                            Label("Importer un événement", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                }
            }
            .refreshable {
                bibliotheque.recharger()
                enLigne.actualiser()
                if acces.complet { await gestion.actualiser() }
            }
            .onAppear {
                bibliotheque.recharger()
                enLigne.actualiser()
                acces.verifier()
                if acces.complet { Task { await gestion.actualiser() } }
                #if !CLIENT
                if acces.complet { Task { await clients.actualiser() } }
                #endif
            }
            .onChange(of: acces.complet) { c in if c { Task { await gestion.actualiser() } } }
            .sheet(isPresented: $accesOuvert) { AccesView() }
            .sheet(item: $partage) { p in FeuillePartage(elements: p.elements) }
            .sheet(isPresented: $nouveauLivre) { NouveauLivreView() }
            .overlay {
                if let t = telechargement {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(t).font(.subheadline)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .confirmationDialog(choixEnLigne.map { "\($0.nom ?? "Événement") · \($0.reference)" } ?? "",
                                isPresented: Binding(get: { choixEnLigne != nil }, set: { if !$0 { choixEnLigne = nil } }),
                                titleVisibility: .visible) {
                if let r = choixEnLigne {
                    if acces.complet {
                        Button("Dupliquer (nouvel événement, nouvelle galerie)") { recuperer(r, copie: true) }
                    }
                    Button("Reprendre sur cet \(Appareil.nom) (même événement, même galerie)") { recuperer(r, copie: false) }
                }
                Button("Annuler", role: .cancel) { choixEnLigne = nil }
            }
            .sheet(item: $formulaire) { f in
                NouvelEvenementView(mode: f.mode)
                    .environmentObject(bibliotheque)
            }
            .sheet(isPresented: $nouvelEvenement) {
                NouvelEvenementView()
                    .environmentObject(bibliotheque)
            }
            .sheet(isPresented: $connexion) {
                ConnexionGoProView(quandPret: { connexion = false }, quandPlusTard: { connexion = false })
                    .environmentObject(ble)
                    .environmentObject(wifi)
            }
            .alert("360 FWI App", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .confirmationDialog("Supprimer cet événement et toutes ses vidéos ?",
                                isPresented: Binding(get: { aSupprimer != nil }, set: { if !$0 { aSupprimer = nil } }),
                                titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) {
                    if let e = aSupprimer { bibliotheque.supprimer(e) }
                    aSupprimer = nil
                }
                Button("Annuler", role: .cancel) { aSupprimer = nil }
            }
        }
    }
}

extension AccueilView {
    /// Télécharge un événement en ligne, puis ouvre sa copie ou le range sur cet iPhone.
    func recuperer(_ r: EvenementsEnLigne.Resume, copie: Bool) {
        choixEnLigne = nil
        telechargement = "Récupération de « \(r.nom ?? r.reference) »…"
        Task {
            do {
                let url = try await EvenementsEnLigne.telecharger(r.reference)
                await MainActor.run {
                    telechargement = nil
                    do {
                        if copie {
                            formulaire = FormulaireOuvert(mode: .copie(try bibliotheque.modeleDepuisFichier(url)))
                        } else {
                            let e = try bibliotheque.importer(url)
                            if let d = e.reglages.dateEvenement {
                                ExpirationApp.programmerRappel(nom: e.reglages.nom, date: d)
                            }
                            message = "« \(e.reglages.nom) » (\(e.reglages.reference ?? "")) est maintenant aussi sur cet \(Appareil.nom). Même galerie : les vidéos de tous les iPhones s'y retrouvent."
                        }
                    } catch {
                        message = error.localizedDescription
                    }
                    try? FileManager.default.removeItem(at: url)
                }
            } catch {
                await MainActor.run {
                    telechargement = nil
                    message = "Récupération impossible : \(error.localizedDescription) Vérifie le réseau et réessaie."
                }
            }
        }
    }

    /// Dossier d'événement ou fichier unique .booth360.json (éditeur PC).
    func importerChoix(_ url: URL) {
        let texte: String
        do {
            let e = try bibliotheque.importer(url)
            if let d = e.reglages.dateEvenement {
                ExpirationApp.programmerRappel(nom: e.reglages.nom, date: d)
            }
            texte = bibliotheque.dernierImportMiseAJour
                ? "« \(e.reglages.nom) » (\(e.reglages.reference ?? "")) était déjà sur l'\(Appareil.nom) : il est mis à jour. Mêmes vidéos, même galerie ; les prochaines vidéos prennent le nouveau cadre et la nouvelle musique."
                : "« \(e.reglages.nom) » importé (\(e.reglages.reference ?? "")).\n\n" + ExpirationApp.messageCreation(pour: e.reglages.dateEvenement)
        } catch {
            texte = error.localizedDescription
        }
        // On attend que la feuille du sélecteur soit fermée avant d'afficher le message.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { message = texte }
    }
}

struct LigneEvenement: View {
    let evenement: EvenementLocal
    let nombreVideos: Int
    var clos = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(evenement.reglages.nom).font(.headline)
            if clos {
                Label("Clôturé", systemImage: "checkmark.seal.fill").font(.caption).foregroundColor(.green)
            }
            if let ref = evenement.reglages.reference {
                Text(ref).font(.caption.monospaced()).foregroundColor(.secondary)
            }
            Text("\(evenement.reglages.dateTexte) · \(evenement.reglages.typesSeance.map(\.titre).joined(separator: ", ")) · \(nombreVideos) fichier\(nombreVideos > 1 ? "s" : "")")
                .font(.subheadline)
                .foregroundColor(.secondary)
            CompteurVue(dossier: evenement.dossier, forfait: evenement.reglages.forfaitPhotos, petit: true)
            if Galerie.configuree && EvenementsEnLigne.enAttente(evenement) {
                Text("Sauvegarde en ligne en attente de réseau")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
    }
}

/// Événement en ligne fait sur un autre iPhone ou sur le PC.
struct LigneEnLigne: View {
    let resume: EvenementsEnLigne.Resume

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(resume.nom ?? "Événement").font(.headline).foregroundColor(.primary)
            Text(resume.reference).font(.caption.monospaced()).foregroundColor(.secondary)
            Text([resume.dateTexte,
                  resume.origine == "PC" ? "préparé sur le PC" : "fait sur un autre iPhone",
                  resume.clotureLe != nil ? "clôturé" : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }
}

/// « GoPro prête » ou « GoPro pas connectée » ; touche pour ouvrir l'écran de connexion.
struct EtatGoProLigne: View {
    @EnvironmentObject var ble: GoProBLE
    @EnvironmentObject var wifi: GoProWiFi

    var body: some View {
        let prete = ble.estPrete && wifi.joignable
        HStack(spacing: 12) {
            Image(systemName: prete ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.title2)
                .foregroundColor(prete ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(prete ? "GoPro prête" : "GoPro pas connectée")
                    .font(.headline)
                    .foregroundColor(.primary)
                Text("Bluetooth \(ble.estPrete ? "✓" : "✗")  ·  Wi-Fi \(wifi.joignable ? "✓" : "✗")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            if !prete {
                Text("Connecter").font(.subheadline)
            }
        }
    }
}
