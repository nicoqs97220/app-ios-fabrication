import Foundation
import StoreKit
import SwiftUI

/// Durées vendues dans « Mon Photobooth Perso » par l'achat intégré d'Apple (décision du 28/12/2026).
/// Une durée achetée d'avance ne commence qu'au moment où le client la démarre : on peut acheter une semaine
/// avant l'événement sans perdre un jour.
enum Duree: String, CaseIterable, Identifiable {
    case evenement, semaine, mois, sixmois, an

    var id: String { "fr.fwi360.monphotobooth." + rawValue }
    var titre: String {
        switch self {
        case .evenement: return "Un événement"
        case .semaine: return "Une semaine"
        case .mois: return "Un mois"
        case .sixmois: return "Six mois"
        case .an: return "Un an"
        }
    }
    var detail: String {
        switch self {
        case .evenement: return "3 jours à partir du démarrage"
        case .semaine: return "7 jours à partir du démarrage"
        case .mois: return "1 mois à partir du démarrage"
        case .sixmois: return "6 mois à partir du démarrage"
        case .an: return "1 an à partir du démarrage"
        }
    }
    func fin(depuis d: Date) -> Date {
        let c = Calendar(identifier: .gregorian)
        switch self {
        case .evenement: return c.date(byAdding: .day, value: 3, to: d)!
        case .semaine: return c.date(byAdding: .day, value: 7, to: d)!
        case .mois: return c.date(byAdding: .month, value: 1, to: d)!
        case .sixmois: return c.date(byAdding: .month, value: 6, to: d)!
        case .an: return c.date(byAdding: .year, value: 1, to: d)!
        }
    }
    init?(produit: String) {
        guard let d = Duree.allCases.first(where: { $0.id == produit }) else { return nil }
        self = d
    }
}

/// Un achat et sa date de démarrage (nil : pas encore démarré).
struct Achat: Equatable, Identifiable {
    let id: UInt64
    let duree: Duree
    let achete: Date
    var demarre: Date?

    var fin: Date? { demarre.map { duree.fin(depuis: $0) } }
    func actif(_ maintenant: Date) -> Bool { fin.map { $0 > maintenant } ?? false }

    /// Fin de l'accès : la plus lointaine des durées en cours.
    static func finAcces(_ l: [Achat], _ maintenant: Date) -> Date? { l.filter { $0.actif(maintenant) }.compactMap(\.fin).max() }
    static func enReserve(_ l: [Achat]) -> [Achat] { l.filter { $0.demarre == nil }.sorted { $0.achete < $1.achete } }
}

/// Dates de démarrage gardées dans le trousseau : elles restent si l'app est supprimée puis réinstallée.
enum Demarrages {
    private static let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "fr.fwi360.monphotobooth.demarrages", kSecAttrAccount: "tous"]

    static func lire() -> [String: Date] {
        var q = base; q[kSecReturnData] = true
        var r: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return [:] }
        return (try? JSONDecoder().decode([String: Date].self, from: d)) ?? [:]
    }

    static func ecrire(_ l: [String: Date]) -> Bool {
        guard let d = try? JSONEncoder().encode(l) else { return false }
        let s = SecItemUpdate(base as CFDictionary, [kSecValueData: d] as CFDictionary)
        if s == errSecSuccess { return true }
        var q = base; q[kSecValueData] = d; q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
final class Passes: ObservableObject {
    static let partage = Passes()
    @Published private(set) var produits: [Product] = []
    @Published private(set) var achats: [Achat] = []
    @Published private(set) var enCours = false
    @Published var message: String?
    private var ecoute: Task<Void, Never>?

    /// Achats signés par Apple, à montrer au serveur.
    private(set) var signatures: [(jws: String, demarre: Double)] = []

    /// La plus lointaine : achats de cet appareil, ou accès donné par le serveur (autre appareil, jours offerts).
    var fin: Date? {
        if Compte.partage.coupe { return nil }
        return [Achat.finAcces(achats, Date()), Compte.partage.fin.flatMap { $0 > Date() ? $0 : nil }].compactMap { $0 }.max()
    }
    var ouvert: Bool { fin != nil }
    var reserve: [Achat] { Achat.enReserve(achats) }

    func demarrer() {
        guard ecoute == nil else { return }
        // Achats validés plus tard (accord d'un parent, banque) ou sur un autre appareil.
        ecoute = Task { for await t in Transaction.updates { if case .verified(let v) = t { await v.finish() }; await relire() } }
        Task { await relire(); await charger() }
    }

    func charger() async {
        do {
            let l = try await Product.products(for: Duree.allCases.map(\.id))
            produits = l.sorted { $0.price < $1.price }
            if l.isEmpty { message = "Les tarifs ne sont pas disponibles pour l'instant." }
        } catch { message = "Pas de réseau : les tarifs ne s'affichent pas. Réessaie." }
    }

    func relire() async {
        let dates = Demarrages.lire()
        var l: [Achat] = [], s: [(jws: String, demarre: Double)] = []
        for await t in Transaction.all {
            // Seuls les achats signés par Apple comptent ; un achat remboursé ne compte plus.
            guard case .verified(let v) = t, let d = Duree(produit: v.productID) else { continue }
            s.append((t.jwsRepresentation, (dates[String(v.id)]?.timeIntervalSince1970 ?? 0) * 1000))
            if v.revocationDate != nil { continue }
            l.append(Achat(id: v.id, duree: d, achete: v.purchaseDate, demarre: dates[String(v.id)]))
        }
        achats = l; signatures = s
        await Compte.partage.synchroniser()
    }

    func acheter(_ p: Product) async {
        guard !enCours else { return }
        enCours = true; message = nil
        defer { enCours = false }
        do {
            switch try await p.purchase() {
            case .success(.verified(let t)):
                await relire()
                await t.finish()
                message = "Merci ! Ta durée est en réserve : démarre-la le jour de ton événement."
            case .success(.unverified): message = "Apple n'a pas confirmé cet achat."
            case .pending: message = "Achat en attente de validation. Il apparaîtra ici tout seul."
            case .userCancelled: break
            @unknown default: break
            }
        } catch { message = "Achat impossible : \(error.localizedDescription)" }
    }

    func demarrer(_ a: Achat) {
        var l = Demarrages.lire()
        guard l[String(a.id)] == nil else { return }
        l[String(a.id)] = Date()
        if Demarrages.ecrire(l) { Task { await relire() } } else { message = "Le démarrage n'a pas pu être enregistré. Réessaie." }
    }

    func restaurer() async {
        do { try await AppStore.sync(); await relire(); message = achats.isEmpty ? "Aucun achat trouvé sur ce compte Apple." : "Achats retrouvés." }
        catch { message = "Achats non retrouvés : \(error.localizedDescription)" }
    }
}

/// Écran des durées : réserve, accès en cours et achat.
struct PassesView: View {
    @ObservedObject var passes = Passes.partage
    @ObservedObject var compte = Compte.partage
    @State private var aDemarrer: Achat?

    var body: some View {
        List {
            if compte.coupe { Label("Accès arrêté par 360 FWI : contacte-nous.", systemImage: "exclamationmark.triangle.fill").foregroundColor(.red) }
            if let fin = passes.fin {
                Section { Label(fin.timeIntervalSince1970 > 4_099_000_000 ? "Accès ouvert" : "Accès ouvert jusqu'au \(fin.formatted(date: .long, time: .shortened))", systemImage: "checkmark.seal.fill").foregroundColor(.green) }
            }
            if !passes.reserve.isEmpty {
                Section {
                    ForEach(passes.reserve) { a in
                        HStack {
                            VStack(alignment: .leading) { Text(a.duree.titre).font(.headline); Text(a.duree.detail).font(.footnote).foregroundColor(.secondary) }
                            Spacer()
                            Button("Démarrer") { aDemarrer = a }.buttonStyle(.borderedProminent)
                        }
                    }
                } header: { Text("En réserve") } footer: { Text("Le temps commence seulement quand tu touches « Démarrer ».") }
            }
            Section {
                ForEach(passes.produits) { p in
                    if let d = Duree(produit: p.id) {
                        Button { Task { await passes.acheter(p) } } label: {
                            HStack {
                                VStack(alignment: .leading) { Text(d.titre).font(.headline); Text(d.detail).font(.footnote).foregroundColor(.secondary) }
                                Spacer()
                                Text(p.displayPrice).font(.headline)
                            }
                        }
                        .disabled(passes.enCours)
                    }
                }
                if passes.produits.isEmpty { Button("Afficher les tarifs") { Task { await passes.charger() } } }
            } header: { Text("Choisir une durée") } footer: { Text("Paiement par ton compte Apple, une seule fois : rien ne se renouvelle tout seul.") }
            if let m = passes.message { Text(m).font(.footnote) }
            Section { Button("Retrouver mes achats") { Task { await passes.restaurer() } } } footer: { Text("Mon Photobooth Perso, by 360 FWI") }
        }
        .navigationTitle("Mon accès")
        .confirmationDialog("Démarrer maintenant ?", isPresented: Binding(get: { aDemarrer != nil }, set: { if !$0 { aDemarrer = nil } }), titleVisibility: .visible, presenting: aDemarrer) { a in
            Button("Oui, démarrer") { passes.demarrer(a) }
            Button("Pas maintenant", role: .cancel) {}
        } message: { a in Text("\(a.duree.titre) : \(a.duree.detail).") }
    }
}
