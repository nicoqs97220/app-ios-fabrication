import SwiftUI
import UIKit

@main
struct Booth360App: App {
    @StateObject var bibliotheque = Bibliotheque()
    @StateObject var ble = GoProBLE()
    @StateObject var wifi = GoProWiFi()
    /// L'écran « Connexion GoPro » s'affiche à chaque ouverture de l'app.
    /// (sauf si la dernière caméra choisie était le DSLR : pas de GoPro à connecter).
    @State var connexionPassee = UserDefaults.standard.string(forKey: "source") == SourcePrise.dslr.rawValue
    @StateObject var acces = Acces.partage

    @Environment(\.scenePhase) var phase

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let e = ProcessInfo.processInfo.environment["ECRAN"] { DemoView(ecran: e) } else { racine }
            #else
            racine
            #endif
        }
        .onChange(of: phase) { p in
            // Remis à chaque retour dans l'app (iOS l'annule quand l'app passe en arrière-plan).
            if p == .active {
                UIApplication.shared.isIdleTimerDisabled = true
                EnvoisEnAttente.partage.relancer()
                EvenementsEnLigne.partage.actualiser()
                Acces.partage.verifier()
                Impression.partage.relancer()
            }
        }
    }

    @ViewBuilder private var racine: some View {
        Group {
            if !acces.connecte {
                ConnexionAppView()
            } else if connexionPassee {
                AccueilView()
            } else {
                ConnexionGoProView(quandPret: { connexionPassee = true },
                                   quandPlusTard: { connexionPassee = true })
            }
        }
        .environmentObject(bibliotheque)
        .environmentObject(ble)
        .environmentObject(wifi)
        .onAppear {
            Mouchard.partage.demarrer()
            wifi.surveiller()
            // Borne : l'écran ne se met jamais en veille tant que l'app est ouverte,
            // pour qu'une prise ou un montage en cours ne soit jamais coupé.
            UIApplication.shared.isIdleTimerDisabled = true
            EnvoisEnAttente.partage.demarrer(racines: [bibliotheque.racine, bibliotheque.documents])
            EvenementsEnLigne.partage.demarrer(bibliotheque: bibliotheque)
        }
    }
}
