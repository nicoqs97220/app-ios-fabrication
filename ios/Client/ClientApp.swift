import SwiftUI
import UIKit

@main
struct ClientApp: App {
    @ObservedObject var porte = Porte.partage
    var body: some Scene { WindowGroup { if porte.etat == .ouverte { Interieur() } else { PorteView() } } }
}

/// Toute l'application : n'existe qu'une fois la porte ouverte.
struct Interieur: View {
    @StateObject var bibliotheque = Bibliotheque()
    @StateObject var ble = GoProBLE()
    @StateObject var wifi = GoProWiFi()
    @Environment(\.scenePhase) var phase

    init() {
        Marque.ouvert = { Passes.partage.ouvert }
        Marque.finAcces = { Passes.partage.fin.flatMap { $0.timeIntervalSince1970 > 4_099_000_000 ? nil : $0 } }
        Marque.demoPossible = { Compte.partage.inscrit && !Compte.partage.coupe && Compte.partage.demos < Compte.demosMax }
        Marque.ecranDemo = { u, r, f in AnyView(DemoView(fichier: u, recommencer: r, fermer: f)) }
        Marque.ecranAcces = { AnyView(NavigationStack { PassesView() }) }
    }

    var body: some View {
            depart
                .environmentObject(bibliotheque)
                .environmentObject(ble)
                .environmentObject(wifi)
                .onAppear {
                    Compte.partage.bibliotheque = bibliotheque
                    EvenementsEnLigne.partage.demarrer(bibliotheque: bibliotheque)
                    Mouchard.partage.demarrer()
                    Passes.partage.demarrer()
                    EnvoisEnAttente.partage.demarrer(racines: [bibliotheque.racine, bibliotheque.documents])
                }
        .onChange(of: phase) { p in
            guard p == .active else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            EnvoisEnAttente.partage.relancer()
            Impression.partage.relancer()
            EvenementsEnLigne.partage.relancer()
            Task { await Passes.partage.relire() }
        }
    }
}

extension Interieur {
    /// Essais automatiques seulement (jamais dans l'app installée) : ouvre directement un écran.
    @ViewBuilder var depart: some View {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["ECRAN"] {
        case "qr": NavigationStack { InscriptionView(qrRecu: "abcdef.abcdefghjkmnpqrstuvwxyz2") }
        case "compte": NavigationStack { CompteView() }
        case "contact": NavigationStack { ContactView() }
        case "temps": List { TempsRestant(fin: Date().addingTimeInterval(5 * 3600 + 900)); TempsRestant(fin: Date().addingTimeInterval(1500)); TempsRestant(fin: Date().addingTimeInterval(3 * 86400 + 7300)); TempsRestant(fin: Date().addingTimeInterval(-60)) }
        case "tele": ScrollView { DiaporamaTeleView(nom: "Mariage Julie & Marc", lien: "https://exemple.fr/d/essai").padding() }
        case "evenement": NavigationStack { EssaiEvenement() }
        case "photographe": EssaiEvenement(photographe: true)
        case "demo": EssaiDemo().preferredColorScheme(.dark)
        default: AccueilClientView()
        }
        #else
        AccueilClientView()
        #endif
    }
}

#if DEBUG
private struct EssaiEvenement: View {
    @EnvironmentObject var b: Bibliotheque
    var photographe = false
    @State private var e: EvenementLocal?
    var body: some View {
        Group { if let e, photographe { PhotographeView(evenement: e) } else if let e { EvenementView(depart: e) } else { ProgressView() } }
            .onAppear { e = b.evenements.first ?? (try? b.creer(nom: "Mariage Julie & Marc", date: Date(), cadre: nil, extensionCadre: "png", musique: nil, dureeCapture: 9, types: [.photo, .boomerang], decompte: 10)) }
    }
}
private struct EssaiDemo: View {
    @State private var u: URL?
    var body: some View {
        Group { if let u { DemoView(fichier: u, recommencer: {}, fermer: {}) } else { ProgressView() } }
            .task {
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("demo-essai.jpg")
                guard let c = MontagePhoto.exemple(0, CGSize(width: 1200, height: 1600)) else { return }
                try? UIImage(cgImage: c).jpegData(compressionQuality: 0.9)?.write(to: f)
                try? FiligraneDemo.photo(f); u = f
            }
    }
}
#endif

struct AccueilClientView: View {
    @EnvironmentObject var bibliotheque: Bibliotheque
    @ObservedObject var passes = Passes.partage
    @ObservedObject var compte = Compte.partage
    @State private var nouveau = false
    @State private var inscription = false
    @State private var fiche = false
    @State private var ensuite: (() -> Void)?
    @State private var acces = false
    @State private var aSupprimer: EvenementLocal?
    @State private var qrRecu: String?
    @State private var contact = false

    /// Un compte est demandé une seule fois, avant le premier événement ou la première durée.
    private func avecCompte(_ f: @escaping () -> Void) {
        if compte.inscrit && !compte.deconnecte { f() } else { ensuite = f; inscription = true }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    EnTeteLogo().listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if !compte.message.isEmpty { Section { Label(compte.message, systemImage: "info.circle.fill") } }
                Section {
                    Button { avecCompte { acces = true } } label: {
                        if compte.coupe {
                            Label(compte.texteArret, systemImage: "exclamationmark.triangle.fill").foregroundColor(.red)
                        } else if let fin = passes.fin {
                            if fin.timeIntervalSince1970 > 4_099_000_000 { Label("Accès ouvert", systemImage: "checkmark.seal.fill").foregroundColor(.green) } else { TempsRestant(fin: fin) }
                        } else if !passes.reserve.isEmpty {
                            Label("Une durée t'attend : touche pour la démarrer", systemImage: "play.circle.fill")
                        } else {
                            Label("Choisir une durée", systemImage: "ticket")
                        }
                    }
                } footer: { Text("Prépare ton événement gratuitement. La durée sert seulement à faire les photos.") }
                Section("Mes événements") {
                    if bibliotheque.evenements.isEmpty {
                        Button { avecCompte { nouveau = true } } label: { Label("Préparer mon premier événement", systemImage: "calendar.badge.plus").font(.headline) }
                    }
                    ForEach(bibliotheque.evenements) { e in
                        NavigationLink { EvenementView(depart: e) } label: {
                            LigneEvenement(evenement: e, nombreVideos: bibliotheque.sorties(de: e).count, clos: Cloture.info(e.dossier) != nil)
                        }
                        .swipeActions { Button(role: .destructive) { aSupprimer = e } label: { Label("Supprimer", systemImage: "trash") } }
                    }
                }
                Section {
                    Button { contact = true } label: { LigneLegende("Contact et assistance", "lifepreserver", "Une question, un souci ? Écris à 360 FWI.") }
                    if let l = Marque.reglages.avis_ios, let u = URL(string: l), u.scheme == "https" {
                        Link(destination: u) { LigneLegende("Noter l'application", "star", "Ton avis sur l'App Store nous aide beaucoup.") }
                    }
                }
            }
            .modifier(FondLogo())
            .onOpenURL { u in
                guard let c = Compte.codeQR(u.absoluteString), compte.deconnecte || !compte.inscrit || !c.hasPrefix((compte.identifiant ?? "?") + ".") else { return }
                qrRecu = c; inscription = true
            }
            .sheet(isPresented: $contact) { NavigationStack { ContactView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { contact = false } } } } }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { if compte.inscrit && !compte.deconnecte { fiche = true } else { inscription = true } } label: { Label("Mon compte", systemImage: "person.crop.circle") }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { avecCompte { nouveau = true } } label: { Label("Nouvel événement", systemImage: "plus.circle.fill") }
                }
            }
            .onAppear { bibliotheque.recharger() }
            .refreshable { await passes.relire() }
            .sheet(isPresented: $inscription, onDismiss: { qrRecu = nil; if compte.inscrit && !compte.deconnecte { let f = ensuite; ensuite = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { f?() } } else { ensuite = nil } }) {
                NavigationStack { InscriptionView(qrRecu: qrRecu).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { inscription = false } } } }
            }
            .sheet(isPresented: $fiche) { NavigationStack { CompteView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { fiche = false } } } } }
            .sheet(isPresented: $nouveau) { NouvelEvenementView().environmentObject(bibliotheque) }
            .sheet(isPresented: $acces) { NavigationStack { PassesView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { acces = false } } } } }
            .confirmationDialog("Supprimer cet événement et toutes ses photos de cet \(Appareil.nom) ?",
                                isPresented: Binding(get: { aSupprimer != nil }, set: { if !$0 { aSupprimer = nil } }), titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { if let e = aSupprimer { bibliotheque.supprimer(e) }; aSupprimer = nil }
                Button("Annuler", role: .cancel) { aSupprimer = nil }
            }
        }
    }
}
