import SwiftUI
import UIKit

/// Impression sur une imprimante du même réseau Wi-Fi, avec l'impression intégrée de l'iPhone et de l'iPad (AirPrint) :
/// gratuite, sans boîtier ni ordinateur. L'imprimante est choisie une fois, puis chaque photo part sans menu.
/// Une photo qui n'a pas pu partir reste dans la file et se réessaie.
@MainActor
final class Impression: NSObject, ObservableObject, UIPrintInteractionControllerDelegate, UIPrinterPickerControllerDelegate {
    static let partage = Impression()

    @Published private(set) var imprimante: String? = UserDefaults.standard.string(forKey: "imprimante.nom")
    @Published private(set) var file: [URL] = []
    @Published private(set) var message: String?
    @Published private(set) var enCours = false
    /// Imprimer tout seul à la fin de chaque photo (réglage de ce téléphone, éteint au départ).
    @Published var automatique = UserDefaults.standard.bool(forKey: "imprimante.auto") {
        didSet { UserDefaults.standard.set(automatique, forKey: "imprimante.auto") }
    }

    private var adresse: URL? { UserDefaults.standard.string(forKey: "imprimante.url").flatMap(URL.init(string:)) }

    /// Fenêtre d'iOS qui liste les imprimantes du réseau.
    func choisir(puis suite: @escaping () -> Void = {}) {
        guard let vue = Self.ecran()?.view else { return }
        let p = UIPrinterPickerController(initiallySelectedPrinter: adresse.map(UIPrinter.init(url:)))
        p.delegate = self
        let fin: UIPrinterPickerController.CompletionHandler = { p, choisie, _ in
            Task { @MainActor in
                guard choisie, let i = p.selectedPrinter else { return }
                UserDefaults.standard.set(i.url.absoluteString, forKey: "imprimante.url")
                UserDefaults.standard.set(i.displayName, forKey: "imprimante.nom")
                self.imprimante = i.displayName
                self.message = nil
                suite()
            }
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            p.present(from: CGRect(x: vue.bounds.midX, y: vue.bounds.midY, width: 1, height: 1), in: vue, animated: true, completionHandler: fin)
        } else {
            p.present(animated: true, completionHandler: fin)
        }
    }

    func oublier() {
        UserDefaults.standard.removeObject(forKey: "imprimante.url")
        UserDefaults.standard.removeObject(forKey: "imprimante.nom")
        imprimante = nil
        automatique = false
        file = []
        message = nil
    }

    func imprimer(_ photo: URL) {
        guard Marque.reglages.impression else { message = "L'impression n'est pas disponible en ce moment."; return }
        guard adresse != nil else { choisir { self.imprimer(photo) }; return }
        file.append(photo)
        relancer()
    }

    func retirer(_ photo: URL) { file.removeAll { $0 == photo } }

    func relancer() {
        guard !enCours, !file.isEmpty else { return }
        enCours = true
        Task {
            while let photo = file.first {
                if !FileManager.default.fileExists(atPath: photo.path) { file.removeFirst(); continue }
                if let e = await envoyer(photo) { message = e; break }
                if !file.isEmpty { file.removeFirst() }
                CompteurPhotos.partage.noterTirage(photo)
                Journal.ajouter(Galerie.dossierEvenement(photo), "\(photo.lastPathComponent) envoyé à l'imprimante \(imprimante ?? "?")")
                message = "Photo envoyée à l'imprimante."
            }
            enCours = false
        }
    }

    /// Renvoie un message d'erreur, ou nil si l'imprimante a reçu la photo.
    private func envoyer(_ photo: URL) async -> String? {
        guard let adresse, let feuille = Self.feuille(photo) else { return "Cette photo n'a pas pu être préparée pour l'impression." }
        let i = UIPrinter(url: adresse)
        let joignable = await withCheckedContinuation { c in i.contactPrinter { c.resume(returning: $0) } }
        guard joignable else {
            return "Imprimante introuvable : vérifie qu'elle est allumée et sur le même Wi-Fi que cet \(Appareil.nom). La photo reste en attente."
        }
        let c = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .photo
        info.orientation = .portrait
        info.jobName = photo.deletingPathExtension().lastPathComponent
        c.printInfo = info
        c.delegate = self
        c.printPageRenderer = PagePhoto(feuille)
        return await withCheckedContinuation { suite in
            var repondu = false
            let lance = c.print(to: i) { _, fait, erreur in
                guard !repondu else { return }
                repondu = true
                suite.resume(returning: fait ? nil : "Impression arrêtée" + (erreur.map { " : \($0.localizedDescription)" } ?? ".") + " La photo reste en attente.")
            }
            if !lance, !repondu {
                repondu = true
                suite.resume(returning: "L'impression n'a pas pu démarrer. La photo reste en attente.")
            }
        }
    }

    /// Feuille 10×15 debout : photo horizontale tournée, bandelette mise deux fois côte à côte (à couper au milieu).
    nonisolated static func feuille(_ photo: URL) -> UIImage? {
        guard let img = UIImage(contentsOfFile: photo.path), img.size.width > 0 else { return nil }
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        func rendre(_ t: CGSize, _ dessin: (CGContext) -> Void) -> UIImage {
            UIGraphicsImageRenderer(size: t, format: f).image { dessin($0.cgContext) }
        }
        let l = img.size.width * img.scale, h = img.size.height * img.scale
        if h / l > 2.5 {
            return rendre(CGSize(width: l * 2, height: h)) { _ in
                img.draw(in: CGRect(x: 0, y: 0, width: l, height: h))
                img.draw(in: CGRect(x: l, y: 0, width: l, height: h))
            }
        }
        if l > h {
            return rendre(CGSize(width: h, height: l)) { c in
                c.translateBy(x: h, y: 0)
                c.rotate(by: .pi / 2)
                img.draw(in: CGRect(x: 0, y: 0, width: l, height: h))
            }
        }
        return img
    }

    /// Place de la photo sur le papier : papier photo rempli bord à bord ; sur un grand papier (A4), taille 10×15 au centre.
    nonisolated static func place(_ image: CGSize, papier: CGRect) -> CGRect {
        let zone = min(papier.width, papier.height) > 340
            ? CGRect(x: papier.midX - 144, y: papier.midY - 216, width: 288, height: 432) : papier
        let el = zone.width / image.width, eh = zone.height / image.height
        // Même forme à 5 % près : on remplit. Sinon (écran 9:16), la photo reste entière avec un bord blanc.
        let e = max(el, eh) / min(el, eh) < 1.05 ? max(el, eh) : min(el, eh)
        return CGRect(x: zone.midX - image.width * e / 2, y: zone.midY - image.height * e / 2, width: image.width * e, height: image.height * e)
    }

    private final class PagePhoto: UIPrintPageRenderer {
        let image: UIImage
        init(_ i: UIImage) { image = i; super.init() }
        override var numberOfPages: Int { 1 }
        override func drawPage(at index: Int, in printableRect: CGRect) {
            image.draw(in: Impression.place(image.size, papier: paperRect))
        }
    }

    nonisolated func printInteractionController(_ c: UIPrintInteractionController, choosePaper papiers: [UIPrintPaper]) -> UIPrintPaper {
        UIPrintPaper.bestPaper(forPageSize: CGSize(width: 288, height: 432), withPapersFrom: papiers)
    }

    nonisolated func printInteractionControllerParentViewController(_ c: UIPrintInteractionController) -> UIViewController? {
        MainActor.assumeIsolated { Self.ecran() }
    }

    nonisolated func printerPickerControllerParentViewController(_ c: UIPrinterPickerController) -> UIViewController? {
        MainActor.assumeIsolated { Self.ecran() }
    }

    private static func ecran() -> UIViewController? {
        let f = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) }.first
        var v = f?.rootViewController
        while let p = v?.presentedViewController, !p.isBeingDismissed { v = p }
        return v
    }
}

/// Réglage de l'imprimante de ce téléphone (écran de l'événement).
struct LigneImprimante: View {
    @ObservedObject var impression = Impression.partage

    @ViewBuilder var body: some View { if Marque.reglages.impression { contenu } }

    @ViewBuilder private var contenu: some View {
        Button { impression.choisir() } label: {
            LabeledContent {
                Text(impression.imprimante ?? "Choisir")
            } label: {
                Label("Imprimante Wi-Fi", systemImage: "printer")
            }
        }
        if impression.imprimante != nil {
            Toggle("Imprimer chaque photo toute seule", isOn: $impression.automatique)
            EtatImpression()
            Button("Ne plus utiliser cette imprimante", role: .destructive) { impression.oublier() }
        }
    }
}

struct EtatImpression: View {
    @ObservedObject var impression = Impression.partage

    var body: some View {
        if impression.enCours {
            Label("Envoi à l'imprimante…", systemImage: "printer").font(.footnote).foregroundColor(.secondary)
        } else if let m = impression.message {
            Text(m).font(.footnote).foregroundColor(impression.file.isEmpty ? .secondary : .orange)
        }
        if !impression.file.isEmpty && !impression.enCours {
            Button("Réessayer (\(impression.file.count) en attente)") { impression.relancer() }.font(.footnote)
        }
    }
}
