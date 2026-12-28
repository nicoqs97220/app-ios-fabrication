import SwiftUI
import UIKit

@main
struct ClientApp: App {
    @StateObject var bibliotheque = Bibliotheque()
    @StateObject var ble = GoProBLE()
    @StateObject var wifi = GoProWiFi()
    @Environment(\.scenePhase) var phase

    init() {
        Marque.ouvert = { Passes.partage.ouvert }
        Marque.ecranAcces = { AnyView(NavigationStack { PassesView() }) }
    }

    var body: some Scene {
        WindowGroup {
            AccueilClientView()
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

    /// Un compte est demandé une seule fois, avant le premier événement ou la première durée.
    private func avecCompte(_ f: @escaping () -> Void) {
        if compte.inscrit && !compte.deconnecte { f() } else { ensuite = f; inscription = true }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 4) {
                        Text("Mon Photobooth Perso").font(.largeTitle.bold()).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                        Text("by 360 FWI").font(.subheadline).foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                if !compte.message.isEmpty { Section { Label(compte.message, systemImage: "info.circle.fill") } }
                Section {
                    Button { avecCompte { acces = true } } label: {
                        if compte.coupe {
                            Label("Accès arrêté : contacte 360 FWI", systemImage: "exclamationmark.triangle.fill").foregroundColor(.red)
                        } else if let fin = passes.fin {
                            Label(fin.timeIntervalSince1970 > 4_099_000_000 ? "Accès ouvert" : "Accès ouvert jusqu'au \(fin.formatted(date: .abbreviated, time: .shortened))", systemImage: "checkmark.seal.fill").foregroundColor(.green)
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
            }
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
            .sheet(isPresented: $inscription, onDismiss: { if compte.inscrit && !compte.deconnecte { let f = ensuite; ensuite = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { f?() } } else { ensuite = nil } }) {
                NavigationStack { InscriptionView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { inscription = false } } } }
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
