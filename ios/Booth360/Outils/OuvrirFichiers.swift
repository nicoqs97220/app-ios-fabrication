import UIKit
import UniformTypeIdentifiers

/// Ouvre le sélecteur de fichiers d'iOS par UIKit, présenté par-dessus l'écran affiché
/// (la façon prévue par Apple), au lieu de le placer dans une feuille SwiftUI.
/// Remplace SelecteurFichier / SelecteurImport : avec eux, « Choisir le cadre… » a figé l'app
/// chez NicosS (13/12/2026) avant même l'ouverture du sélecteur.
enum OuvrirFichiers {
    /// Gardé tant que le sélecteur est ouvert (le sélecteur ne garde pas son délégué).
    private static var delegue: Delegue?

    /// - copie: true → iOS copie le fichier dans l'app avant de nous le donner (cadre, son) ;
    ///   false → dossier ou fichier ouvert sur place (import d'un événement).
    static func choisir(types: [UTType], copie: Bool = true, choisi: @escaping (URL) -> Void) {
        guard let haut = ecranDuHaut() else { return }
        let p = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: copie)
        p.allowsMultipleSelection = false
        let d = Delegue(choisi: choisi)
        delegue = d
        p.delegate = d
        haut.present(p, animated: true)
    }

    /// L'écran tout en haut (par exemple la feuille « Nouvel événement »).
    private static func ecranDuHaut() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene?.windows.first?.rootViewController
        while let suivant = vc?.presentedViewController, !suivant.isBeingDismissed { vc = suivant }
        return vc
    }

    private final class Delegue: NSObject, UIDocumentPickerDelegate {
        let choisi: (URL) -> Void
        init(choisi: @escaping (URL) -> Void) { self.choisi = choisi }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { choisi(url) }
            OuvrirFichiers.delegue = nil
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            OuvrirFichiers.delegue = nil
        }
    }
}
