import SwiftUI

/// Ligne de menu avec une petite légende : chaque bouton dit ce qui va se passer (demande de NicosS, 28/12/2026).
struct LigneLegende: View {
    let titre: String
    let icone: String
    let legende: String
    init(_ titre: String, _ icone: String, _ legende: String) { self.titre = titre; self.icone = icone; self.legende = legende }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(titre)
                Text(legende).font(.footnote).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } icon: { Image(systemName: icone) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(titre)
        .accessibilityHint(legende)
    }
}

/// Temps d'accès restant, mis à jour chaque minute : vert, puis orange dans les deux dernières heures.
struct TempsRestant: View {
    let fin: Date

    static func texte(_ fin: Date, _ maintenant: Date = Date()) -> String {
        let m = Int((fin.timeIntervalSince(maintenant) / 60).rounded(.up))
        if m <= 0 { return "Ton accès est terminé" }
        let j = m / 1440, h = m % 1440 / 60, mn = m % 60
        if j > 0 { return "Il te reste \(j) jour\(j > 1 ? "s" : "")" + (h > 0 ? " et \(h) h" : "") }
        if h > 0 { return "Il te reste \(h) h" + (mn > 0 ? String(format: " %02d", mn) : "") }
        return "Il te reste \(mn) min"
    }

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 30)) { t in
            let reste = fin.timeIntervalSince(t.date)
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.texte(fin, t.date)).font(.headline)
                    if reste > 0 {
                        Text("Jusqu'au \(fin.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundColor(.secondary)
                    }
                }
            } icon: { Image(systemName: reste > 0 ? "clock.fill" : "clock.badge.exclamationmark") }
            .foregroundColor(reste <= 0 ? .red : reste < 7200 ? .orange : .green)
        }
        .accessibilityIdentifier("temps-restant")
    }
}

/// Diaporama sur grand écran : ce que le lien fait, étape par étape, avant de l'envoyer.
struct DiaporamaTeleView: View {
    let nom: String
    let lien: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Les photos de l'événement défilent en grand sur une télé ou un ordinateur. Rien n'est envoyé à part un lien.").font(.headline)
            etape(1, "Envoie-toi le lien, ou recopie-le dans l'ordinateur.")
            etape(2, "Ouvre-le sur l'ordinateur branché à la télé, ou dans le navigateur de la télé.")
            etape(3, "Touche « Plein écran ». Les photos changent toutes les 6 secondes et les nouvelles arrivent toutes seules.")
            Label("Il faut Internet sur la télé ou l'ordinateur. Les vidéos ne passent pas, seulement les photos et les GIF.", systemImage: "wifi")
                .font(.footnote).foregroundColor(.secondary)
            BlocQREtLien(titre: nom, lien: lien, message: "Diaporama « \(nom) » : ouvre ce lien sur l'ordinateur ou la télé, puis touche « Plein écran ».")
        }
    }

    private func etape(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline).foregroundColor(.white).frame(width: 28, height: 28).background(Circle().fill(Color.accentColor))
            Text(t).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Le logo 360 FWI en filigrane très clair, incliné, derrière les listes.
struct FondLogo: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background {
            ZStack(alignment: .bottomTrailing) {
                Color(.systemGroupedBackground)
                Image("Logo360FWI").renderingMode(.template).resizable().scaledToFit().foregroundColor(.primary).opacity(0.05) // clair
                    .frame(width: 420).rotationEffect(.degrees(-14)).offset(x: 110, y: 60)
            }
            .ignoresSafeArea()
        }
    }
}
