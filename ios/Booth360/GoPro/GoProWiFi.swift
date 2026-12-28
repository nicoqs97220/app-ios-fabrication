import Foundation
import NetworkExtension

/// Wi-Fi de la GoPro : vérifie que l'iPhone la joint (10.5.5.9:8080), tente de rejoindre son réseau
/// tout seul, puis liste et télécharge les vidéos (API HTTP Open GoPro).
///
/// Rejoindre un réseau tout seul (NEHotspotConfiguration) demande une autorisation Apple réservée
/// aux comptes développeur payants. Avec l'identifiant gratuit de SideStore, iOS refusera sans doute :
/// l'écran de connexion affiche alors le nom du réseau et le mot de passe à saisir une fois dans Réglages.
/// iOS s'en souvient ensuite et rejoint la GoPro dès qu'elle allume son Wi-Fi.
final class GoProWiFi: ObservableObject {
    enum EssaiAuto: Equatable {
        case pasEncore
        case enCours
        case accepte
        case refuse(String)
    }

    @Published private(set) var joignable = false
    @Published private(set) var essaiAuto: EssaiAuto = .pasEncore

    static let adresse = "http://10.5.5.9:8080"

    private var minuteur: Timer?
    private var verificationEnCours = false

    /// Requêtes courtes, uniquement par le Wi-Fi (jamais par la 4G).
    private let sessionVerification: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1.5
        c.timeoutIntervalForResource = 2
        c.allowsCellularAccess = false
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    private let sessionTransfert: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 600
        c.allowsCellularAccess = false
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    // MARK: - Vérification toutes les 2 secondes

    func surveiller() {
        guard minuteur == nil else { return }
        verifier()
        minuteur = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.verifier()
        }
    }

    func arreterSurveillance() {
        minuteur?.invalidate()
        minuteur = nil
    }

    func verifier() {
        guard !verificationEnCours, let url = URL(string: Self.adresse + "/gopro/camera/state") else { return }
        verificationEnCours = true
        sessionVerification.dataTask(with: url) { [weak self] _, reponse, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.verificationEnCours = false
                let ok = reponse is HTTPURLResponse
                if self.joignable != ok { self.joignable = ok }
            }
        }.resume()
    }

    // MARK: - Rejoindre le réseau de la GoPro

    func rejoindre(ssid: String, motDePasse: String) {
        guard !ssid.isEmpty else { return }
        essaiAuto = .enCours
        let configuration = NEHotspotConfiguration(ssid: ssid, passphrase: motDePasse, isWEP: false)
        configuration.joinOnce = false
        NEHotspotConfigurationManager.shared.apply(configuration) { [weak self] erreur in
            DispatchQueue.main.async {
                guard let self else { return }
                if let e = erreur as NSError?,
                   !(e.domain == NEHotspotConfigurationErrorDomain && e.code == NEHotspotConfigurationError.alreadyAssociated.rawValue) {
                    self.essaiAuto = .refuse(e.localizedDescription)
                } else {
                    self.essaiAuto = .accepte
                }
                self.verifier()
            }
        }
    }

    // MARK: - Vidéos de la GoPro

    struct Media: Hashable {
        let dossier: String
        let nom: String
        let creation: Int
    }

    private struct ListeMedias: Decodable {
        struct Dossier: Decodable {
            let d: String
            let fs: [Fichier]?
        }

        struct Fichier: Decodable {
            let n: String
            let cre: String?
        }

        let media: [Dossier]?
    }

    func medias() async throws -> [Media] {
        guard let url = URL(string: Self.adresse + "/gopro/media/list") else { return [] }
        let (data, reponse) = try await sessionTransfert.data(from: url)
        guard (reponse as? HTTPURLResponse)?.statusCode == 200 else {
            throw ErreurGoPro.wifi("La GoPro ne donne pas la liste de ses vidéos.")
        }
        let liste = try JSONDecoder().decode(ListeMedias.self, from: data)
        return (liste.media ?? []).flatMap { dossier in
            (dossier.fs ?? []).compactMap { f -> Media? in
                guard f.n.uppercased().hasSuffix(".MP4") else { return nil }
                return Media(dossier: dossier.d, nom: f.n, creation: Int(f.cre ?? "") ?? 0)
            }
        }
    }

    /// Attend la vidéo qui vient d'être tournée (absente de la liste d'avant).
    func attendreNouvelleVideo(avant: Set<Media>, delai: TimeInterval = 20) async throws -> Media {
        let limite = Date().addingTimeInterval(delai)
        while Date() < limite {
            if let liste = try? await medias() {
                let nouvelles = liste.filter { !avant.contains($0) }
                if let derniere = nouvelles.max(by: { ($0.creation, $0.nom) < ($1.creation, $1.nom) }) {
                    return derniere
                }
            }
            try await Task.sleep(nanoseconds: 700_000_000)
        }
        throw ErreurGoPro.wifi("La GoPro n'a pas enregistré de nouvelle vidéo. Vérifie la carte SD.")
    }

    func telecharger(_ media: Media, vers destination: URL) async throws {
        guard let url = URL(string: "\(Self.adresse)/videos/DCIM/\(media.dossier)/\(media.nom)") else {
            throw ErreurGoPro.wifi("Adresse de la vidéo invalide.")
        }
        let (fichierTemporaire, reponse) = try await sessionTransfert.download(from: url)
        guard (reponse as? HTTPURLResponse)?.statusCode == 200 else {
            throw ErreurGoPro.wifi("Transfert de la vidéo refusé par la GoPro.")
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: fichierTemporaire, to: destination)
    }
}
