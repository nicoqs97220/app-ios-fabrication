import SwiftUI
import UIKit

/// Écran guidé « Connexion GoPro », comme sur Touchpix : à chaque ouverture de l'app
/// et avant chaque séance tant que la GoPro n'est pas prête. Deux étapes, coche verte automatique.
struct ConnexionGoProView: View {
    @EnvironmentObject var ble: GoProBLE
    @EnvironmentObject var wifi: GoProWiFi

    var quandPret: () -> Void
    var quandPlusTard: (() -> Void)?

    @State var erreurWiFi: String?

    private var bluetoothOK: Bool { ble.estPrete }
    private var wifiOK: Bool { wifi.joignable }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Allume la GoPro. Puis suis les 2 étapes.")
                        .font(.title3)

                    EtapeConnexion(numero: 1, titre: "Connecte-toi au Bluetooth de la GoPro", fait: bluetoothOK) {
                        etapeBluetooth
                    }

                    EtapeConnexion(numero: 2, titre: "Connecte-toi au Wi-Fi de la GoPro", fait: wifiOK) {
                        etapeWiFi
                    }

                    if bluetoothOK && wifiOK {
                        Button(action: quandPret) {
                            Label("C'est prêt", systemImage: "checkmark.circle.fill")
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, minHeight: 54)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    }

                    if let quandPlusTard {
                        Button("Continuer sans GoPro", action: quandPlusTard)
                            .font(.footnote)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                    }
                }
                .padding()
            }
            .navigationTitle("Connexion GoPro")
        }
        .onAppear {
            wifi.surveiller()
            if !ble.estPrete && ble.dejaAppairee { ble.connecter() }
            if ble.estPrete && !wifi.joignable { allumerWiFi() }
        }
        .onChange(of: ble.estPrete) { prete in
            if prete && !wifi.joignable { allumerWiFi() }
        }
    }

    // MARK: - Étape 1

    @ViewBuilder private var etapeBluetooth: some View {
        if !ble.dejaAppairee {
            Text("Première fois ? Mets la GoPro en mode appairage : glisse vers le bas › Préférences › Connexions › Connecter un appareil › GoPro Quik.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        if let texte = texteBluetooth {
            Text(texte)
                .font(.subheadline)
                .foregroundColor(couleurBluetooth)
        }
        switch ble.etat {
        case .recherche, .connexion:
            HStack(spacing: 10) {
                ProgressView()
                Text(ble.etat == .recherche ? "Je cherche la GoPro…" : "Connexion…")
            }
        default:
            Button {
                ble.connecter()
            } label: {
                Label("Connecter", systemImage: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var texteBluetooth: String? {
        switch ble.etat {
        case .bluetoothCoupe: return "Le Bluetooth de l'\(Appareil.nom) est coupé. Allume-le dans le Centre de contrôle."
        case .nonAutorise: return "Autorise le Bluetooth : Réglages › 360 FWI App › Bluetooth."
        case .erreur(let message): return message
        default: return nil
        }
    }

    private var couleurBluetooth: Color {
        switch ble.etat {
        case .erreur, .bluetoothCoupe, .nonAutorise: return .orange
        default: return .secondary
        }
    }

    // MARK: - Étape 2

    @ViewBuilder private var etapeWiFi: some View {
        if !bluetoothOK {
            Text("Fais d'abord l'étape 1.")
                .font(.subheadline)
                .foregroundColor(.secondary)
        } else if ble.wifiEnCours {
            HStack(spacing: 10) {
                ProgressView()
                Text("La GoPro allume son Wi-Fi…")
            }
        } else if let ssid = ble.ssid, let motDePasse = ble.motDePasse {
            if wifi.essaiAuto == .enCours {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("L'\(Appareil.nom) essaie de rejoindre le réseau…")
                }
            }
            Text("Si ça ne passe pas tout seul :")
                .font(.subheadline)
            Text("Réglages › Wi-Fi › choisis ce réseau.")
                .font(.headline)
            InfoCopiable(titre: "Réseau", valeur: ssid)
            InfoCopiable(titre: "Mot de passe", valeur: motDePasse)
            Text("Puis reviens ici. La coche passe au vert toute seule.")
                .font(.footnote)
                .foregroundColor(.secondary)
            Text("Si l'\(Appareil.nom) demande l'accès au réseau local, touche Autoriser.")
                .font(.footnote)
                .foregroundColor(.secondary)
            HStack(spacing: 10) {
                ProgressView()
                Text("J'attends la GoPro…")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            Button("Rallumer le Wi-Fi de la GoPro") { allumerWiFi() }
                .font(.footnote)
        } else {
            if let erreurWiFi {
                Text(erreurWiFi)
                    .font(.subheadline)
                    .foregroundColor(.orange)
            }
            Button {
                allumerWiFi()
            } label: {
                Label("Allumer le Wi-Fi de la GoPro", systemImage: "wifi")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func allumerWiFi() {
        erreurWiFi = nil
        ble.allumerWiFi { resultat in
            switch resultat {
            case .success(let identifiants):
                wifi.rejoindre(ssid: identifiants.0, motDePasse: identifiants.1)
            case .failure(let e):
                erreurWiFi = e.localizedDescription
            }
        }
    }
}

/// Une étape numérotée ; le numéro devient une coche verte quand c'est fait.
struct EtapeConnexion<Contenu: View>: View {
    let numero: Int
    let titre: String
    let fait: Bool
    @ViewBuilder let contenu: () -> Contenu

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(fait ? Color.green : Color.secondary.opacity(0.2))
                    .frame(width: 36, height: 36)
                if fait {
                    Image(systemName: "checkmark")
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)
                } else {
                    Text("\(numero)")
                        .font(.headline)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(titre)
                    .font(.headline)
                    .foregroundColor(fait ? .green : .primary)
                if !fait { contenu() }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
        .animation(.easeInOut, value: fait)
    }
}

/// Texte en gros caractères avec bouton Copier.
struct InfoCopiable: View {
    let titre: String
    let valeur: String
    @State var copie = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titre)
                .font(.caption)
                .foregroundColor(.secondary)
            HStack {
                Text(valeur)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .textSelection(.enabled)
                Spacer()
                Button(copie ? "Copié" : "Copier") {
                    UIPasteboard.general.string = valeur
                    copie = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copie = false }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground)))
    }
}
