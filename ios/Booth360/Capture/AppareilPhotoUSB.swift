import Foundation
import ImageCaptureCore
import UIKit

/// Image en direct du Canon, à part pour ne redessiner que l'aperçu.
final class ImageDirecteDSLR: ObservableObject {
    @Published var image: UIImage?
}

/// Appareil photo (DSLR ou hybride) branché en USB : aperçu en direct, déclenchement, récupération de la photo.
/// Apple fournit le canal (ImageCaptureCore, `requestSendPTPCommand`). L'appareil donne la liste des commandes
/// qu'il connaît, et l'app choisit le langage : Canon EOS, Nikon, ou commande standard ; sinon, le bouton de l'appareil.
/// Ordre des commandes : documentation du projet libre libgphoto2 (Canon 2000D = 04a9:32e1).
@MainActor
final class AppareilPhotoUSB: NSObject, ObservableObject {
    static let partage = AppareilPhotoUSB()

    enum Langage: String {
        case canon = "Canon EOS"
        case nikon = "Nikon"
        case sony = "Sony"
        case standard = "standard"
        case bouton = "bouton de l'appareil seulement"
    }

    enum Etat: Equatable {
        case absent
        case refuse
        case connexion
        case pret
        case erreur(String)
    }

    @Published private(set) var etat: Etat = .absent
    @Published private(set) var nom = "Appareil photo"
    @Published private(set) var langage: Langage = .bouton
    private var commandes: Set<UInt16> = []
    /// Dernières étapes, affichées sur l'écran de connexion (aucune donnée de client).
    @Published private(set) var lignes: [String] = []
    let direct = ImageDirecteDSLR()

    private var navigateur: ICDeviceBrowser?
    private var appareil: ICCameraDevice?
    private var catalogueLu = false
    private var modeDistance = false
    /// Mode photographe : l'app écoute seulement. Elle ne déclenche pas, ne change aucun réglage, et les originaux restent sur la carte.
    private var ecoute = false
    /// Photos déjà connues (carte au branchement, ou déjà reçues) : la même peut être annoncée deux fois.
    private var vues: Set<UInt32> = []
    private var cartePassee = false
    private var prochainTour = Date.distantPast
    /// Photos RAW reçues de suite sans JPEG : l'appareil est réglé en RAW seul.
    @Published private(set) var brutesDeSuite = 0
    #if DEBUG
    /// Faux appareil des essais (outils/faux-appareil.py), à la place du câble.
    private var faux: (url: URL, marque: Int)?
    #endif
    private var marqueUSB: Int {
        #if DEBUG
        if let faux { return faux.marque }
        #endif
        return Int(appareil?.usbVendorID ?? 0)
    }
    private var transaction: UInt32 = 1
    private var viseFaite = false
    private var tacheApercu: Task<Void, Never>?
    private var tacheVeille: Task<Void, Never>?
    private var posesLibres: UInt32?
    private var fichiersNouveaux: [ICCameraFile] = []
    private var objets: [ObjetPhoto] = []

    private struct ObjetPhoto {
        let poignee: UInt32
        let format: UInt16
        let taille: Int
        /// Photo gardée dans la mémoire du Canon : il attend qu'on dise « bien reçue ».
        let aLiberer: Bool
    }

    private enum Op {
        static let presentation: UInt16 = 0x1001     // GetDeviceInfo
        static let ficheObjet: UInt16 = 0x1008       // GetObjectInfo
        static let objetEntier: UInt16 = 0x1009      // GetObject
        static let declencher: UInt16 = 0x100E       // InitiateCapture
        static let morceau: UInt16 = 0x101B          // GetPartialObject
        static let poignees: UInt16 = 0x1007         // GetObjectHandles
        // Sony, réglé sur « PC à distance »
        static let sonyConnexion: UInt16 = 0x9201    // SDIO_Connect
        static let sonyFiche: UInt16 = 0x9202        // SDIO_GetExtDeviceInfo
        static let sonyReglages: UInt16 = 0x9209     // SDIO_GetAllExtDevicePropInfo
        // Canon EOS
        static let regler: UInt16 = 0x9110           // SetDevicePropValueEx
        static let modeDistance: UInt16 = 0x9114     // SetRemoteMode
        static let modeEvenements: UInt16 = 0x9115   // SetEventMode
        static let evenements: UInt16 = 0x9116       // GetEvent
        static let bienRecu: UInt16 = 0x9117         // TransferComplete
        static let placeLibre: UInt16 = 0x911A       // PCHDDCapacity
        static let resterAllume: UInt16 = 0x911D     // KeepDeviceOn
        static let appuyer: UInt16 = 0x9128          // RemoteReleaseOn
        static let relacher: UInt16 = 0x9129         // RemoteReleaseOff
        static let ancienDeclencheur: UInt16 = 0x910F // RemoteRelease (EOS plus anciens)
        static let imageDirecte: UInt16 = 0x9153     // GetViewFinderData
        // Nikon
        static let nikonEvenements: UInt16 = 0x90C7
        static let nikonEvenementsZ: UInt16 = 0x941C // GetEventEx, boîtiers récents
        static let nikonPret: UInt16 = 0x90C8
        static let nikonDirect: UInt16 = 0x9201
        static let nikonFinDirect: UInt16 = 0x9202
        static let nikonImage: UInt16 = 0x9203
        static let nikonDeclencher: UInt16 = 0x9207
    }

    private enum Reglage {
        static let posesLibres: UInt32 = 0xD11B
        static let destination: UInt32 = 0xD11C
        static let sortieDirecte: UInt32 = 0xD1B0
        static let modeDirect: UInt32 = 0xD1B1
    }

    private static let ok: UInt16 = 0x2001
    private static let occupe: UInt16 = 0x2019
    private static let pasEncore: UInt16 = 0xA102

    var estPret: Bool { etat == .pret }

    // MARK: - Connexion

    /// Cherche le Canon branché. Sans effet si la recherche tourne déjà.
    func chercher() {
        guard navigateur == nil else { return }
        let n = ICDeviceBrowser()
        n.delegate = self
        let masque = ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
        n.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: masque) ?? .camera
        navigateur = n
        noter("Recherche de l'appareil photo")
        n.requestContentsAuthorization { statut in
            let autorise = statut == ICAuthorizationStatus.authorized
            let brut = statut.rawValue
            Task { @MainActor in
                self.noter("Autorisation : \(brut)")
                guard autorise else {
                    self.navigateur = nil
                    self.etat = .refuse
                    return
                }
                n.start()
            }
        }
    }

    /// Repart de zéro (câble rebranché, Canon éteint puis rallumé, app revenue de l'arrière-plan).
    func relancer() {
        oublierAppareil()
        navigateur?.stop()
        navigateur?.delegate = nil
        navigateur = nil
        etat = .absent
        chercher()
    }

    private func oublierAppareil() {
        tacheApercu?.cancel()
        tacheApercu = nil
        tacheVeille?.cancel()
        tacheVeille = nil
        if let a = appareil {
            a.delegate = nil
            if a.hasOpenSession { a.requestCloseSession() }
        }
        appareil = nil
        catalogueLu = false
        modeDistance = false
        langage = .bouton
        commandes = []
        viseFaite = false
        posesLibres = nil
        fichiersNouveaux = []
        objets = []
        vues = []
        cartePassee = false
        brutesDeSuite = 0
        direct.image = nil
    }

    private func brancher(_ a: ICCameraDevice) {
        guard appareil == nil else { return }
        appareil = a
        nom = a.name ?? "Appareil photo"
        etat = .connexion
        noter("Trouvé : \(nom) (\(String(format: "%04x:%04x", a.usbVendorID, a.usbProductID)))")
        a.delegate = self
        a.requestOpenSession()
    }

    private func sessionOuverte(erreur: String?) {
        if let erreur {
            noter("Connexion refusée : \(erreur)")
            etat = .erreur("L'appareil photo ne répond pas. Éteins-le, rallume-le, puis touche « Chercher à nouveau ».")
            return
        }
        noter("Connecté, lecture de la carte")
        let a = appareil
        Task {
            // La carte est lue par iOS avant les commandes ; au-delà de 25 s on essaie quand même.
            for _ in 0..<100 where !self.catalogueLu {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard a === self.appareil, a != nil else { return }
            self.noter(self.catalogueLu ? "Carte lue" : "Carte pas finie de lire, on continue")
            do {
                try await self.prendreLaMain()
            } catch {
                // Pas de commande à distance : le bouton du Canon peut encore marcher.
                self.noter("Commande à distance impossible : \(error.localizedDescription)")
            }
            guard a === self.appareil else { return }
            self.etat = .pret
            self.garderAllume()
        }
    }

    /// Passe le Canon en commande à distance et lui dit d'envoyer les photos à l'app.
    private func prendreLaMain() async throws {
        let p = try await envoyer(Op.presentation)
        commandes = Self.commandesConnues(p.donnees)
        let marque = marqueUSB
        if marque == 0x04A9, commandes.isEmpty || commandes.contains(Op.modeDistance) || commandes.contains(Op.evenements) {
            langage = .canon
        } else if ecoute, marque == 0x054C, commandes.contains(Op.sonyConnexion) {
            langage = .sony
        } else if marque == 0x04B0, ecoute ? (commandes.contains(Op.nikonEvenements) || commandes.contains(Op.nikonEvenementsZ))
                                           : (commandes.contains(Op.nikonDeclencher) && commandes.contains(Op.nikonEvenements)) {
            langage = .nikon
        } else if commandes.contains(Op.declencher) {
            langage = .standard
        } else {
            langage = .bouton
        }
        noter("\(commandes.count) commandes connues, langage \(langage.rawValue)\(ecoute ? ", écoute seule" : "")")
        if ecoute {
            try await ouvrirEcoute()
            return
        }
        guard langage == .canon else {
            modeDistance = langage != .bouton
            if modeDistance { noter("Prêt à déclencher") }
            return
        }
        try await exiger(Op.modeDistance, [1], "commande à distance")
        try await exiger(Op.modeEvenements, [1], "suivi des photos")
        // La liste peut s'allonger une fois la commande à distance ouverte.
        if let p = try? await envoyer(Op.presentation) { commandes.formUnion(Self.commandesConnues(p.donnees)) }
        for _ in 0..<5 {
            if try await lireEvenements() == 0 { break }
        }
        try await regler(Reglage.destination, 4, "photos vers l'app")
        try await annoncerPlace()
        modeDistance = true
        noter("Prêt à déclencher")
    }

    /// Mode photographe : on demande seulement à être prévenu des nouvelles photos.
    private func ouvrirEcoute() async throws {
        switch langage {
        case .canon:
            // Les EOS M veulent un autre mode (libgphoto2, is_canon_eos_m), sauf le M6 Mark II.
            let hybrideM = nom.hasPrefix("Canon EOS M") && !nom.contains("M6 Mark II")
            try await exiger(Op.modeDistance, [hybrideM ? 0x15 : 1], "écoute de l'appareil")
            try await exiger(Op.modeEvenements, [1], "suivi des photos")
            for _ in 0..<10 {
                if try await lireEvenements() == 0 { break }
            }
            objets = []   // ce qui était déjà sur la carte
        case .nikon:
            _ = try await lireEvenements()
            objets = []
        case .sony:
            try await exiger(Op.sonyConnexion, [1, 0, 0], "connexion Sony 1")
            try await exiger(Op.sonyConnexion, [2, 0, 0], "connexion Sony 2")
            for _ in 0..<20 {
                if let r = try? await envoyer(Op.sonyFiche, [0x12C, 1]), r.code == Self.ok, r.donnees.count > 2 { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            try await exiger(Op.sonyConnexion, [3, 0, 0], "connexion Sony 3")
        default:
            _ = try await nouveauxSurLaCarte()
            if marqueUSB == 0x054C { noter("Sony : mettre la connexion USB sur « PC à distance » dans le menu de l'appareil") }
        }
        modeDistance = langage != .bouton
        noter("Prêt à recevoir les photos")
    }

    private func annoncerPlace() async throws {
        let r = try await envoyer(Op.placeLibre, [0x0FFF_FFFF, 0x1000, 1])
        if r.code != Self.ok && r.code != Self.occupe { noter("Place libre : réponse \(hexa(r.code))") }
        // Le Canon met un instant à enregistrer la place : la première photo serait perdue sinon.
        for _ in 0..<12 {
            _ = try await lireEvenements()
            if let p = posesLibres, p > 0 { break }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    /// Le Canon s'éteint tout seul sinon.
    private func garderAllume() {
        tacheVeille?.cancel()
        tacheVeille = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if Task.isCancelled { return }
                if self.modeDistance && self.tacheApercu == nil {
                    _ = try? await self.envoyer(self.signeDeVie)
                }
            }
        }
    }

    /// Petite commande sans effet, pour savoir si l'appareil répond (et l'empêcher de s'éteindre sur Canon).
    private var signeDeVie: UInt16 { langage == .canon ? Op.resterAllume : Op.presentation }

    /// EOS d'avant la commande « appuyer / relâcher ».
    private var ancienCanon: Bool { !commandes.contains(Op.appuyer) && commandes.contains(Op.ancienDeclencheur) }

    /// GetDeviceInfo : version, extension, texte, mode, puis la liste des commandes.
    nonisolated private static func commandesConnues(_ d: Data) -> Set<UInt16> {
        guard d.count > 12 else { return [] }
        var o = 8
        o += 1 + 2 * Int(d[d.startIndex + o])   // texte : nombre de lettres puis 2 octets par lettre
        o += 2
        guard o + 4 <= d.count else { return [] }
        let n = Int(d.u32(o))
        o += 4
        guard n > 0, n < 2000, o + 2 * n <= d.count else { return [] }
        return Set((0..<n).map { d.u16(o + 2 * $0) })
    }

    // MARK: - Séance

    /// À appeler avant une séance : attend que le Canon soit prêt et vérifie qu'il répond encore.
    func preparer() async throws {
        if etat == .pret {
            if !modeDistance { return }
            if let r = try? await envoyer(signeDeVie, delai: 4), r.code == Self.ok || r.code == Self.occupe { return }
            noter("Plus de réponse, nouvelle connexion")
            relancer()
        } else if etat != .connexion {
            relancer()
        }
        for _ in 0..<140 {
            switch etat {
            case .pret: return
            case .refuse: throw ErreurMontage.message(Self.texteRefus)
            case .erreur(let m): throw ErreurMontage.message(m)
            default: try await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        throw ErreurMontage.message("Appareil photo introuvable. Vérifie qu'il est allumé et que le câble est bien enfoncé des deux côtés.")
    }

    static let texteRefus = "Autorise l'appareil photo : Réglages › \(Marque.app) › Appareil photo."

    func demarrerApercu() async {
        guard modeDistance, tacheApercu == nil else { return }
        do {
            switch langage {
            case .canon:
                try await regler(Reglage.modeDirect, 1, "aperçu")
                try await regler(Reglage.sortieDirecte, 2, "aperçu vers l'app")
            case .nikon:
                guard commandes.contains(Op.nikonDirect) else { return }
                let r = try await envoyer(Op.nikonDirect)
                guard r.code == Self.ok || r.code == Self.occupe else { throw ErreurMontage.message("réponse \(hexa(r.code))") }
                await attendreNikon(secondes: 2)
            default:
                return   // pas de commande standard pour l'aperçu
            }
        } catch {
            noter("Aperçu impossible : \(error.localizedDescription)")
            return
        }
        tacheApercu = Task {
            var rates = 0
            var premiere = true
            while !Task.isCancelled {
                do {
                    let nikon = self.langage == .nikon
                    let r = nikon ? try await self.envoyer(Op.nikonImage, delai: 5)
                                  : try await self.envoyer(Op.imageDirecte, [0x0020_0000, 0, 0], delai: 5)
                    if Task.isCancelled { return }
                    if r.code == Self.ok, let d = nikon ? Self.jpegDedans(r.donnees) : Self.jpegDirect(r.donnees), let i = UIImage(data: d) {
                        self.direct.image = i
                        rates = 0
                        if premiere { premiere = false; self.noter("Aperçu reçu") }
                        try await Task.sleep(nanoseconds: 30_000_000)
                    } else {
                        rates += 1
                        if rates == 60 { self.noter("Pas d'image en direct (\(self.hexa(r.code)))") }
                        try await Task.sleep(nanoseconds: 80_000_000)
                    }
                } catch {
                    if Task.isCancelled { return }
                    rates += 20
                    if rates > 100 { self.noter("Aperçu arrêté : \(error.localizedDescription)"); return }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
        }
    }

    /// `garderImage` : la dernière image reste à l'écran pendant la photo.
    func arreterApercu(garderImage: Bool = false) async {
        if let t = tacheApercu {
            t.cancel()
            await t.value
            tacheApercu = nil
            if langage == .nikon {
                _ = try? await envoyer(Op.nikonFinDirect)
                await attendreNikon(secondes: 2)
            } else {
                try? await regler(Reglage.sortieDirecte, 0, "fin de l'aperçu")
            }
        }
        if !garderImage { direct.image = nil }
    }

    /// Dernière seconde du compte à rebours : miroir baissé et mise au point, pour déclencher sans attendre.
    func viser() async {
        guard modeDistance, !viseFaite else { return }
        await arreterApercu(garderImage: true)
        await viderAnciennes()
        guard langage == .canon, !ancienCanon else { viseFaite = true; return }
        guard let r = try? await envoyer(Op.appuyer, [1, 0]) else { return }
        if r.code == Self.ok { viseFaite = true } else { noter("Mise au point : réponse \(hexa(r.code))") }
    }

    /// Déclenche et renvoie la photo (JPEG).
    func prendre() async throws -> Data {
        guard modeDistance else {
            throw ErreurMontage.message("L'appareil photo ne se laisse pas déclencher par l'app. Active « Déclencher avec le bouton de l'appareil ».")
        }
        await viser()
        if langage != .canon || ancienCanon { return try await prendreSimple() }
        var r = try await envoyer(Op.appuyer, [2, 0])
        await relacher()
        if r.code != Self.ok { noter("Déclenchement : réponse \(hexa(r.code))") }
        if let d = try await attendrePhoto(secondes: r.code == Self.ok ? 6 : 1) { return d }

        // Mise au point ratée (pièce sombre) : on déclenche quand même, sans mise au point.
        noter("Deuxième essai sans mise au point")
        _ = try await envoyer(Op.appuyer, [1, 1])
        r = try await envoyer(Op.appuyer, [2, 1])
        await relacher()
        if let d = try await attendrePhoto(secondes: 10) { return d }
        noter("Aucune photo reçue (\(hexa(r.code)))")
        envoyerRapport()
        throw ErreurMontage.message("L'appareil photo n'a pas envoyé de photo. Vérifie le cache de l'objectif, la batterie, et que la qualité d'image est en JPEG.")
    }

    /// Nikon, commande standard et EOS anciens : une seule commande déclenche.
    private func prendreSimple() async throws -> Data {
        viseFaite = false
        // Nikon : avec mise au point (FFFFFFFE), sinon sans (FFFFFFFF) ; photo sur la carte (0).
        let essais: [(UInt16, [UInt32])]
        switch langage {
        case .nikon: essais = [(Op.nikonDeclencher, [0xFFFF_FFFE, 0]), (Op.nikonDeclencher, [0xFFFF_FFFF, 0])]
        case .canon: essais = [(Op.ancienDeclencheur, [])]
        default: essais = [(Op.declencher, [0, 0])]
        }
        for (code, p) in essais {
            var r = try await envoyer(code, p, delai: 15)
            for _ in 0..<20 where r.code == Self.occupe {
                try await Task.sleep(nanoseconds: 100_000_000)
                r = try await envoyer(code, p, delai: 15)
            }
            if r.code != Self.ok { noter("Déclenchement : réponse \(hexa(r.code))"); continue }
            if langage == .nikon { await attendreNikon(secondes: 10) }
            if let d = try await attendrePhoto(secondes: 15) { return d }
        }
        noter("Aucune photo reçue")
        envoyerRapport()
        throw ErreurMontage.message("L'appareil photo n'a pas envoyé de photo. Essaie « Déclencher avec le bouton de l'appareil ».")
    }

    private func attendreNikon(secondes: Double) async {
        let fin = Date().addingTimeInterval(secondes)
        while Date() < fin {
            guard let r = try? await envoyer(Op.nikonPret), r.code == Self.occupe else { return }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
    }

    /// Mode de secours : quelqu'un appuie sur le bouton du Canon, l'app récupère la photo.
    func attendreBouton() async throws -> Data {
        await viderAnciennes()
        if let d = try await attendrePhoto(secondes: 120) { return d }
        envoyerRapport()
        throw ErreurMontage.message("Aucune photo reçue de l'appareil photo en 2 minutes.")
    }

    // MARK: - Mode photographe

    /// Entre dans le mode écoute (ou le quitte). L'appareil est rebranché proprement, sans garder les réglages du photobooth.
    func ecouter(_ oui: Bool) {
        guard ecoute != oui else { if oui && !estPret { chercher() }; return }
        ecoute = oui
        if oui { relancer() } else {
            oublierAppareil()
            navigateur?.stop()
            navigateur?.delegate = nil
            navigateur = nil
            etat = .absent
        }
    }

    /// Donne chaque photo JPEG prise avec le bouton de l'appareil, dans l'ordre, jusqu'à l'arrêt de la tâche.
    func recevoir(_ traiter: (Data) async -> Void) async {
        var rates = 0
        while !Task.isCancelled {
            guard estPret else {
                if case .erreur = etat {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if case .erreur = etat, !Task.isCancelled { relancer() }
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
                continue
            }
            do {
                if let d = try await photoSuivante() { await traiter(d) } else { try await Task.sleep(nanoseconds: 250_000_000) }
                rates = 0
            } catch is CancellationError {
                return
            } catch {
                rates += 1
                noter("Photo pas reçue : \(error.localizedDescription)")
                if rates >= 3, estPret { rates = 0; relancer() }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func photoSuivante() async throws -> Data? {
        switch langage {
        case .canon, .nikon: _ = try await lireEvenements()
        case .sony: try await lireSony()
        default:
            if Date() >= prochainTour {
                prochainTour = Date().addingTimeInterval(1.2)
                for n in (try? await nouveauxSurLaCarte()) ?? [] { try await ajouterDepuisFiche(n) }
            }
        }
        while let o = objets.first {
            if langage != .sony, vues.contains(o.poignee) { objets.removeFirst(); continue }
            // 0x3801 et 0x3808 = JPEG. Le reste (RAW, HEIF, vidéo) n'est pas téléchargé, sauf Sony qui n'envoie la suite qu'après.
            let jpeg = o.format == 0x3801 || o.format == 0x3808
            guard jpeg || langage == .sony else {
                objets.removeFirst(); vues.insert(o.poignee); brutesDeSuite += 1
                continue
            }
            let d = try await telecharger(o)   // en cas d'échec, la photo reste dans la liste et sera redemandée
            objets.removeFirst()
            vues.insert(o.poignee)
            if Self.estJpeg(d) { brutesDeSuite = 0; return d }
            brutesDeSuite += 1
        }
        while !fichiersNouveaux.isEmpty {   // annoncées par iOS
            let f = fichiersNouveaux.removeFirst()
            guard !vues.contains(f.ptpObjectHandle) else { continue }
            vues.insert(f.ptpObjectHandle)
            guard ["jpg", "jpeg"].contains(((f.name ?? "") as NSString).pathExtension.lowercased()) else { brutesDeSuite += 1; continue }
            let d = try await lire(f)
            if Self.estJpeg(d) { brutesDeSuite = 0; noter("Photo reçue par iOS : \(d.count / 1024) Ko"); return d }
        }
        return nil
    }

    /// Autres marques : compare la carte à ce qu'on connaît déjà. Le premier passage note ce qui s'y trouve.
    private func nouveauxSurLaCarte() async throws -> [UInt32] {
        guard commandes.contains(Op.poignees) else { return [] }
        let r = try await envoyer(Op.poignees, [0xFFFF_FFFF, 0, 0])
        guard r.code == Self.ok, r.donnees.count >= 4 else { return [] }
        let n = min(Int(r.donnees.u32(0)), (r.donnees.count - 4) / 4)
        let l = (0..<n).map { r.donnees.u32(4 + 4 * $0) }
        let nouvelles = l.filter { !vues.contains($0) }
        if !cartePassee { cartePassee = true; vues.formUnion(l); noter("\(n) fichiers déjà sur la carte"); return [] }
        return nouvelles
    }

    private func ajouterDepuisFiche(_ poignee: UInt32) async throws {
        let f = try await envoyer(Op.ficheObjet, [poignee])
        guard f.code == Self.ok, f.donnees.count >= 12 else { return }   // pas encore finie d'écrire : au prochain tour
        guard f.donnees.u16(4) != 0x3001 else { vues.insert(poignee); return }
        guard !objets.contains(where: { $0.poignee == poignee }) else { return }
        objets.append(ObjetPhoto(poignee: poignee, format: f.donnees.u16(4), taille: Int(f.donnees.u32(8)), aLiberer: false))
    }

    /// Sony garde la photo dans sa mémoire et lève un drapeau (réglage D215 au-dessus de 8000) ; elle se lit toujours au même endroit.
    private func lireSony() async throws {
        guard objets.isEmpty else { return }
        let r = try await envoyer(Op.sonyReglages)
        guard r.code == Self.ok, let i = r.donnees.range(of: Data([0x15, 0xD2, 0x04, 0x00])) else { return }
        let o = i.lowerBound - r.donnees.startIndex + 8
        guard o + 2 <= r.donnees.count, r.donnees.u16(o) > 0x8000 else { return }
        try await ajouterDepuisFiche(0xFFFF_C001)
    }

    #if DEBUG
    /// Essais : le faux appareil prend la place du câble.
    func brancherFaux(_ url: URL, marque: Int, nom n: String) async {
        ecoute = true
        oublierAppareil()
        faux = (url, marque)
        nom = n
        do { try await prendreLaMain(); etat = .pret } catch { noter("Faux appareil : \(error.localizedDescription)"); etat = .erreur(error.localizedDescription) }
    }

    private func envoyerFaux(_ url: URL, _ commande: Data) async throws -> (code: UInt16, donnees: Data) {
        var q = URLRequest(url: url)
        q.httpMethod = "POST"
        q.httpBody = commande
        let (d, r) = try await URLSession.shared.data(for: q)
        return (UInt16((r as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Code") ?? "") ?? 0, d)
    }
    #endif

    private func relacher() async {
        _ = try? await envoyer(Op.relacher, [2])
        _ = try? await envoyer(Op.relacher, [1])
        viseFaite = false
    }

    /// Photos prises avant la séance (bouton touché par erreur) : oubliées, pour ne pas les donner au client suivant.
    private func viderAnciennes() async {
        fichiersNouveaux = []
        if modeDistance { _ = try? await lireEvenements() }
        for o in objets where o.aLiberer { _ = try? await envoyer(Op.bienRecu, [o.poignee]) }
        objets = []
    }

    private func attendrePhoto(secondes: Double) async throws -> Data? {
        let fin = Date().addingTimeInterval(secondes)
        var brute = false
        while Date() < fin {
            try Task.checkCancellation()
            if modeDistance { _ = try await lireEvenements() }
            while !objets.isEmpty {
                let o = objets.removeFirst()
                // 0x3801 = JPEG ; 0xB101/B103/B104 = RAW Canon ; 0x3000 = inconnu (RAW Nikon) : pas téléchargé.
                let estBrute = [0x3000, 0xB101, 0xB103, 0xB104].contains(o.format)
                if estBrute {
                    brute = true
                    if o.aLiberer { _ = try? await envoyer(Op.bienRecu, [o.poignee]) }
                    continue
                }
                let d = try await telecharger(o)
                if Self.estJpeg(d) { return d }
                noter("Fichier reçu illisible (\(hexa(o.format)), \(d.count) octets)")
            }
            if let f = fichiersNouveaux.first {
                fichiersNouveaux.removeFirst()
                let d = try await lire(f)
                if Self.estJpeg(d) { noter("Photo reçue par la carte : \(d.count / 1024) Ko"); return d }
                brute = true
            }
            try await Task.sleep(nanoseconds: 120_000_000)
        }
        if brute {
            throw ErreurMontage.message("L'appareil photo est réglé en RAW. Dans son menu, mets la qualité d'image en JPEG (L).")
        }
        return nil
    }

    private func telecharger(_ o: ObjetPhoto) async throws -> Data {
        // Fujifilm (04CB) lit mal les photos par morceaux : https://github.com/gphoto/libgphoto2/issues/653
        if langage == .sony || marqueUSB == 0x04CB || (!commandes.isEmpty && !commandes.contains(Op.morceau)) {
            var r = try await envoyer(Op.objetEntier, [o.poignee], delai: 60)
            for _ in 0..<20 where r.code == Self.occupe {
                try await Task.sleep(nanoseconds: 100_000_000)
                r = try await envoyer(Op.objetEntier, [o.poignee], delai: 60)
            }
            guard r.code == Self.ok else { throw ErreurMontage.message("La photo n'est pas arrivée (\(hexa(r.code))).") }
            if o.aLiberer { _ = try? await envoyer(Op.bienRecu, [o.poignee]) }
            return r.donnees
        }
        guard o.taille > 0, o.taille < 80_000_000 else {
            throw ErreurMontage.message("Taille de photo anormale (\(o.taille)).")
        }
        var tout = Data(capacity: o.taille)
        while tout.count < o.taille {
            try Task.checkCancellation()
            let reste = min(1_048_576, o.taille - tout.count)
            let r = try await envoyer(Op.morceau, [o.poignee, UInt32(tout.count), UInt32(reste)], delai: 20)
            if r.code == Self.occupe { try await Task.sleep(nanoseconds: 100_000_000); continue }
            guard r.code == Self.ok, !r.donnees.isEmpty else {
                throw ErreurMontage.message("La photo n'est pas arrivée en entier (\(hexa(r.code))).")
            }
            tout.append(r.donnees)
        }
        if o.aLiberer { _ = try? await envoyer(Op.bienRecu, [o.poignee]) }
        noter("Photo reçue : \(tout.count / 1024) Ko")
        return tout
    }

    private func lire(_ f: ICCameraFile) async throws -> Data {
        let uneFois = UneFois<Data>()
        return try await withCheckedThrowingContinuation { (s: CheckedContinuation<Data, Error>) in
            uneFois.poser(s)
            f.requestReadData(atOffset: 0, length: f.fileSize) { d, e in
                if let d, !d.isEmpty { uneFois.finir(.success(d)) }
                else { uneFois.finir(.failure(e ?? ErreurMontage.message("Photo illisible sur la carte."))) }
            }
            uneFois.limiter(30)
        }
    }

    // MARK: - Évènements du Canon

    /// Lit ce que le Canon a à dire. Renvoie le nombre d'évènements.
    private func lireEvenements() async throws -> Int {
        if langage == .nikon { return try await lireEvenementsNikon() }
        guard langage == .canon else { return 0 }   // standard : la photo arrive par `didAdd`
        let r = try await envoyer(Op.evenements)
        guard r.code == Self.ok else { return 0 }
        let d = r.donnees
        var o = 0, n = 0
        while o + 8 <= d.count {
            let taille = Int(d.u32(o)), code = d.u32(o + 4)
            if taille < 8 || o + taille > d.count || (taille == 8 && code == 0) { break }
            n += 1
            switch code {
            case 0xC186 where taille >= 24, 0xC1A9 where taille >= 24:     // photo en mémoire, à venir chercher
                objets.append(ObjetPhoto(poignee: d.u32(o + 8), format: d.u16(o + 12), taille: Int(d.u32(o + 20)), aLiberer: true))
            case 0xC181 where taille >= 32, 0xC1A7 where taille >= 32, 0xC1B6 where taille >= 32:     // photo ajoutée sur la carte
                let f = d.u16(o + 16)
                if f != 0x3001 {                        // 0x3001 = dossier
                    objets.append(ObjetPhoto(poignee: d.u32(o + 8), format: f, taille: Int(d.u32(o + 28)), aLiberer: false))
                }
            case 0xC189 where taille >= 16:             // réglage changé
                if d.u32(o + 8) == Reglage.posesLibres { posesLibres = d.u32(o + 12) }
            default: break
            }
            o += taille
        }
        return n
    }

    /// Nikon : un nombre, puis pour chaque évènement un code et un numéro d'objet.
    private func lireEvenementsNikon() async throws -> Int {
        if !commandes.contains(Op.nikonEvenements) { return try await lireEvenementsNikonZ() }
        let r = try await envoyer(Op.nikonEvenements)
        guard r.code == Self.ok, r.donnees.count >= 2 else { return 0 }
        let d = r.donnees
        let n = min(Int(d.u16(0)), (d.count - 2) / 6)
        for i in 0..<n where d.u16(2 + 6 * i) == 0x4002 {
            let poignee = d.u32(4 + 6 * i)
            let f = try await envoyer(Op.ficheObjet, [poignee])
            guard f.code == Self.ok, f.donnees.count >= 12, f.donnees.u16(4) != 0x3001 else { continue }
            objets.append(ObjetPhoto(poignee: poignee, format: f.donnees.u16(4), taille: Int(f.donnees.u32(8)), aLiberer: false))
        }
        return n
    }

    /// Nikon récents : chaque évènement a un nombre variable de paramètres.
    private func lireEvenementsNikonZ() async throws -> Int {
        let r = try await envoyer(Op.nikonEvenementsZ)
        guard r.code == Self.ok, r.donnees.count >= 4 else { return 0 }
        let d = r.donnees
        let n = Int(d.u16(0))
        var o = 4
        for _ in 0..<n {
            guard o + 4 <= d.count else { break }
            let code = d.u16(o), p = Int(d.u16(o + 2))
            guard p <= 5, o + 4 + 4 * p <= d.count else { break }
            if code == 0x4002, p >= 1 { try await ajouterDepuisFiche(d.u32(o + 4)) }
            o += 4 + 4 * p
        }
        return n
    }

    // MARK: - Commandes

    private func regler(_ reglage: UInt32, _ valeur: UInt32, _ quoi: String) async throws {
        var d = Data()
        for v in [UInt32(12), reglage, valeur] { d.ajouter32(v) }
        for essai in 0..<8 {
            let r = try await envoyer(Op.regler, sortie: d)
            if r.code == Self.ok { return }
            if r.code != Self.occupe || essai == 7 {
                throw ErreurMontage.message("\(quoi) : réponse \(hexa(r.code))")
            }
            _ = try await lireEvenements()
            try await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private func exiger(_ code: UInt16, _ p: [UInt32], _ quoi: String) async throws {
        let r = try await envoyer(code, p)
        guard r.code == Self.ok else { throw ErreurMontage.message("\(quoi) : réponse \(hexa(r.code))") }
    }

    // Une seule commande à la fois sur le câble.
    private var cableOccupe = false
    private var fileAttente: [CheckedContinuation<Void, Never>] = []

    private func envoyer(_ code: UInt16, _ parametres: [UInt32] = [], sortie: Data? = nil,
                         delai: Double = 10) async throws -> (code: UInt16, donnees: Data) {
        if cableOccupe {
            await withCheckedContinuation { fileAttente.append($0) }
        } else {
            cableOccupe = true
        }
        defer {
            if fileAttente.isEmpty { cableOccupe = false } else { fileAttente.removeFirst().resume() }
        }
        // Bloc de commande PTP : longueur, type 1, code, numéro, paramètres (petit-boutiste).
        var c = Data()
        c.ajouter32(UInt32(12 + 4 * parametres.count))
        c.ajouter16(1)
        c.ajouter16(code)
        c.ajouter32(transaction)
        for p in parametres { c.ajouter32(p) }
        transaction &+= 1
        #if DEBUG
        if let faux { return try await envoyerFaux(faux.url, c + (sortie ?? Data())) }
        #endif
        guard let a = appareil else { throw ErreurMontage.message("Appareil photo débranché.") }

        let uneFois = UneFois<(Data, Data)>()
        let (donnees, reponse) = try await withCheckedThrowingContinuation { (s: CheckedContinuation<(Data, Data), Error>) in
            uneFois.poser(s)
            a.requestSendPTPCommand(c, outData: sortie) { d, r, e in
                if let e { uneFois.finir(.failure(e)) } else { uneFois.finir(.success((d, r))) }
            }
            uneFois.limiter(delai)
        }
        guard reponse.count >= 8 else { throw ErreurMontage.message("Réponse de l'appareil photo illisible (\(reponse.count) octets).") }
        return (reponse.u16(6), Self.sansEntete(donnees))
    }

    /// Certaines versions d'iOS laissent l'en-tête de 12 octets devant les données.
    nonisolated private static func sansEntete(_ d: Data) -> Data {
        guard d.count >= 12, Int(d.u32(0)) == d.count, d.u16(4) == 2 else { return d }
        return Data(d.dropFirst(12))
    }

    /// L'image en direct arrive en blocs (longueur, type, contenu) ; types 1, 9 et 11 = JPEG.
    nonisolated private static func jpegDirect(_ d: Data) -> Data? {
        var o = 0
        while o + 8 <= d.count {
            let taille = Int(d.u32(o)), type = d.u32(o + 4)
            guard taille >= 8, o + taille <= d.count else { return nil }
            if type == 1 || type == 9 || type == 11 {
                let debut = d.startIndex + o
                return d.subdata(in: (debut + 8)..<(debut + taille))
            }
            o += taille
        }
        return nil
    }

    /// Nikon met un en-tête de longueur variable devant l'image : on cherche le début du JPEG.
    nonisolated private static func jpegDedans(_ d: Data) -> Data? {
        guard let i = d.range(of: Data([0xFF, 0xD8, 0xFF])) else { return nil }
        return Data(d[i.lowerBound...])
    }

    nonisolated private static func estJpeg(_ d: Data) -> Bool {
        d.count > 1000 && d.u16(0) == 0xD8FF
    }

    // MARK: - Rapport

    private static let heure: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private func noter(_ t: String) {
        lignes.append("\(Self.heure.string(from: Date()))  \(t)")
        if lignes.count > 80 { lignes.removeFirst(lignes.count - 80) }
        Mouchard.noteSiSeance("DSLR : \(t)")
    }

    private func hexa(_ c: UInt16) -> String { String(format: "%04X", c) }

    /// Envoie les étapes à 360 FWI (rapports de l'app), pour corriger sans deviner.
    func envoyerRapport(fini: ((Bool) -> Void)? = nil) {
        Mouchard.partage.rapport(type: "dslr", texte: lignes.joined(separator: "\n"), fini: fini)
    }
}

// MARK: - Retours d'iOS

extension AppareilPhotoUSB: ICDeviceBrowserDelegate {
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let a = device as? ICCameraDevice else { return }
        Task { @MainActor in self.brancher(a) }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        Task { @MainActor in self.debranche(device) }
    }
}

extension AppareilPhotoUSB: ICCameraDeviceDelegate {
    private func debranche(_ d: ICDevice) {
        guard let a = appareil, a === d else { return }
        noter("Débranché ou éteint")
        oublierAppareil()
        etat = .absent
    }

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        let texte = error?.localizedDescription
        Task { @MainActor in
            guard self.appareil === device else { return }
            self.sessionOuverte(erreur: texte)
        }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        Task { @MainActor in
            guard self.appareil === device else { return }
            self.noter("Connexion fermée")
            self.oublierAppareil()
            self.etat = .erreur("La connexion à l'appareil photo s'est fermée. Touche « Chercher à nouveau ».")
        }
    }

    nonisolated func didRemove(_ device: ICDevice) {
        Task { @MainActor in self.debranche(device) }
    }

    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        Task { @MainActor in self.catalogueLu = true }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        Task { @MainActor in
            guard self.appareil === camera, self.catalogueLu else { return }   // avant : photos déjà sur la carte
            self.fichiersNouveaux += items.compactMap { $0 as? ICCameraFile }
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
}

// MARK: - Outils

/// Une réponse et une seule : iOS peut répondre deux fois, ou jamais (câble arraché).
private final class UneFois<T>: @unchecked Sendable {
    private let verrou = NSLock()
    private var suite: CheckedContinuation<T, Error>?

    func poser(_ s: CheckedContinuation<T, Error>) {
        verrou.lock(); defer { verrou.unlock() }
        suite = s
    }

    func finir(_ r: Result<T, Error>) {
        verrou.lock()
        let s = suite
        suite = nil
        verrou.unlock()
        s?.resume(with: r)
    }

    func limiter(_ secondes: Double) {
        DispatchQueue.global().asyncAfter(deadline: .now() + secondes) {
            self.finir(.failure(ErreurMontage.message("L'appareil photo n'a pas répondu à temps.")))
        }
    }
}

private extension Data {
    func u16(_ o: Int) -> UInt16 {
        guard o + 2 <= count else { return 0 }
        let i = startIndex + o
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func u32(_ o: Int) -> UInt32 {
        UInt32(u16(o)) | UInt32(u16(o + 2)) << 16
    }

    mutating func ajouter16(_ v: UInt16) {
        append(UInt8(v & 0xFF)); append(UInt8(v >> 8))
    }

    mutating func ajouter32(_ v: UInt32) {
        ajouter16(UInt16(v & 0xFFFF)); ajouter16(UInt16(v >> 16))
    }
}
