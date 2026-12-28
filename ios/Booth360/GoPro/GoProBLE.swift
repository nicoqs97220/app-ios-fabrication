import Foundation
import CoreBluetooth

// Pilotage de la GoPro (HERO9 Black et suivantes) en Bluetooth, d'après l'API officielle Open GoPro :
// https://gopro.github.io/OpenGoPro/docs/ble/
// Le Bluetooth sert à commander (enregistrer, arrêter, allumer le Wi-Fi) ;
// le Wi-Fi de la GoPro sert ensuite à récupérer la vidéo (voir GoProWiFi.swift).

enum UUIDGoPro {
    static func gp(_ code: String) -> CBUUID { CBUUID(string: "b5f9\(code)-aa8d-11e3-9046-0002a5d5c51b") }

    static let serviceControle = CBUUID(string: "FEA6")
    static let serviceWiFi = gp("0001")
    static let ssid = gp("0002")
    static let motDePasse = gp("0003")
    static let commande = gp("0072")
    static let reponseCommande = gp("0073")
    static let reglages = gp("0074")
    static let reponseReglages = gp("0075")
    static let requete = gp("0076")
    static let reponseRequete = gp("0077")

    static let notifications: Set<CBUUID> = [reponseCommande, reponseReglages, reponseRequete]

    static func reponse(pour uuid: CBUUID) -> CBUUID {
        switch uuid {
        case reglages: return reponseReglages
        case requete: return reponseRequete
        default: return reponseCommande
        }
    }
}

enum ErreurGoPro: LocalizedError {
    case pasConnectee
    case delai(String)
    case refus(String)
    case wifi(String)

    var errorDescription: String? {
        switch self {
        case .pasConnectee: return "La GoPro n'est pas connectée en Bluetooth."
        case .delai(let quoi): return "La GoPro ne répond pas (\(quoi))."
        case .refus(let quoi): return "La GoPro a refusé : \(quoi)."
        case .wifi(let message): return message
        }
    }
}

/// Toutes les méthodes s'appellent depuis le fil principal ; CoreBluetooth répond aussi sur le fil principal.
final class GoProBLE: NSObject, ObservableObject {
    enum Etat: Equatable {
        case inactif
        case bluetoothCoupe
        case nonAutorise
        case recherche
        case connexion
        case pret
        case erreur(String)
    }

    @Published private(set) var etat: Etat = .inactif
    @Published private(set) var nomCamera: String?
    @Published private(set) var ssid: String?
    @Published private(set) var motDePasse: String?
    @Published private(set) var wifiEnCours = false

    var estPrete: Bool { etat == .pret }
    var dejaAppairee: Bool { UserDefaults.standard.string(forKey: Self.cleIdentifiant) != nil }

    private static let cleIdentifiant = "gopro.identifiant"

    private struct Attente {
        let jeton: Int
        let fin: (Result<[UInt8], Error>) -> Void
    }

    private struct Tampon {
        var attendu: Int
        var donnees: [UInt8]
    }

    private var central: CBCentralManager?
    private var camera: CBPeripheral?
    private var caracs: [CBUUID: CBCharacteristic] = [:]
    private var servicesRestants = 0
    private var abonnementsRestants = Set<CBUUID>()
    private var tampons: [CBUUID: Tampon] = [:]
    private var attentes: [String: Attente] = [:]
    private var lectures: [CBUUID: (Result<Data, Error>) -> Void] = [:]
    private var jeton = 0
    private var minuteurMaintien: Timer?
    private var minuteurRecherche: Timer?
    private var connexionDemandee = false

    // MARK: - Connexion

    func connecter() {
        connexionDemandee = true
        if central == nil {
            // La suite se fait dans centralManagerDidUpdateState, une fois le Bluetooth prêt.
            central = CBCentralManager(delegate: self, queue: .main)
            return
        }
        demarrerConnexion()
    }

    private func demarrerConnexion() {
        guard let central else { return }
        switch central.state {
        case .poweredOn: break
        case .poweredOff: etat = .bluetoothCoupe; return
        case .unauthorized: etat = .nonAutorise; return
        case .unsupported: etat = .erreur("Pas de Bluetooth sur cet appareil."); return
        default: return
        }
        if etat == .pret, camera?.state == .connected { return }
        if etat == .recherche || etat == .connexion { return }
        etat = .recherche
        if let dejaReliee = central.retrieveConnectedPeripherals(withServices: [UUIDGoPro.serviceControle]).first {
            relier(dejaReliee)
            return
        }
        central.scanForPeripherals(withServices: [UUIDGoPro.serviceControle], options: nil)
        minuteurRecherche?.invalidate()
        minuteurRecherche = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self, self.etat == .recherche else { return }
            self.central?.stopScan()
            self.etat = .erreur("GoPro introuvable. Allume-la, rapproche-la de l'iPhone, puis touche Connecter.")
        }
    }

    func deconnecter() {
        connexionDemandee = false
        if let camera { central?.cancelPeripheralConnection(camera) }
    }

    private func relier(_ p: CBPeripheral) {
        minuteurRecherche?.invalidate()
        central?.stopScan()
        camera = p
        p.delegate = self
        nomCamera = p.name
        etat = .connexion
        central?.connect(p, options: nil)
        // Laisse le temps d'accepter la demande d'appairage d'iOS.
        minuteurRecherche = Timer.scheduledTimer(withTimeInterval: 40, repeats: false) { [weak self] _ in
            guard let self, self.etat == .connexion else { return }
            if let camera = self.camera { self.central?.cancelPeripheralConnection(camera) }
            self.toutArreter(.erreur("La GoPro ne répond pas. Vérifie qu'elle est allumée, puis touche Connecter."))
        }
    }

    /// Après connexion : attendre que la GoPro soit prête (Get Hardware Info), puis maintenir la liaison.
    private func preparer() {
        attendrePrete(essais: 10) { [weak self] in
            guard let self else { return }
            if let id = self.camera?.identifier.uuidString {
                UserDefaults.standard.set(id, forKey: Self.cleIdentifiant)
            }
            self.etat = .pret
            self.demarrerMaintien()
        }
    }

    private func attendrePrete(essais: Int, puis: @escaping () -> Void) {
        envoyer([0x3C], sur: UUIDGoPro.commande, delai: 2) { [weak self] resultat in
            if case .success(let rep) = resultat, rep.count >= 2, rep[1] == 0 {
                puis()
            } else if essais <= 1 {
                puis()  // ancienne version du logiciel GoPro : on continue quand même
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self?.attendrePrete(essais: essais - 1, puis: puis)
                }
            }
        }
    }

    /// Sans message toutes les 3 s, la GoPro se met en veille.
    private func demarrerMaintien() {
        minuteurMaintien?.invalidate()
        minuteurMaintien = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.envoyer([0x5B, 0x01, 0x42], sur: UUIDGoPro.reglages, delai: 3) { _ in }
        }
    }

    private func toutArreter(_ nouvelEtat: Etat) {
        minuteurMaintien?.invalidate()
        minuteurMaintien = nil
        minuteurRecherche?.invalidate()
        caracs.removeAll()
        tampons.removeAll()
        abonnementsRestants.removeAll()
        let enAttente = attentes.values
        attentes.removeAll()
        enAttente.forEach { $0.fin(.failure(ErreurGoPro.pasConnectee)) }
        let lecturesEnAttente = lectures.values
        lectures.removeAll()
        lecturesEnAttente.forEach { $0(.failure(ErreurGoPro.pasConnectee)) }
        wifiEnCours = false
        etat = nouvelEtat
    }

    // MARK: - Commandes

    func demarrerEnregistrement(fin: @escaping (Result<Void, Error>) -> Void) {
        commande([0x01, 0x01, 0x01], "démarrer l'enregistrement", fin)
    }

    func arreterEnregistrement(fin: @escaping (Result<Void, Error>) -> Void) {
        commande([0x01, 0x01, 0x00], "arrêter l'enregistrement", fin)
    }

    /// Mode vidéo (groupe de préréglages 1000).
    func passerEnVideo(fin: @escaping (Result<Void, Error>) -> Void) {
        commande([0x3E, 0x02, 0x03, 0xE8], "passer en vidéo", fin)
    }

    /// Allume le point d'accès Wi-Fi de la GoPro, puis lit son nom et son mot de passe.
    func allumerWiFi(fin: @escaping (Result<(String, String), Error>) -> Void) {
        wifiEnCours = true
        commande([0x17, 0x01, 0x01], "allumer le Wi-Fi") { [weak self] _ in
            // Même en cas de refus (Wi-Fi déjà allumé), on lit les identifiants.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self?.lireIdentifiantsWiFi(fin: fin)
            }
        }
    }

    private func lireIdentifiantsWiFi(fin: @escaping (Result<(String, String), Error>) -> Void) {
        lire(UUIDGoPro.ssid) { [weak self] r1 in
            guard let self else { return }
            switch r1 {
            case .failure(let e):
                self.wifiEnCours = false
                fin(.failure(e))
            case .success(let d1):
                self.lire(UUIDGoPro.motDePasse) { r2 in
                    self.wifiEnCours = false
                    switch r2 {
                    case .failure(let e):
                        fin(.failure(e))
                    case .success(let d2):
                        let nom = String(decoding: d1, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
                        let mdp = String(decoding: d2, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
                        self.ssid = nom
                        self.motDePasse = mdp
                        fin(.success((nom, mdp)))
                    }
                }
            }
        }
    }

    private func commande(_ message: [UInt8], _ quoi: String, _ fin: @escaping (Result<Void, Error>) -> Void) {
        envoyer(message, sur: UUIDGoPro.commande) { resultat in
            switch resultat {
            case .success(let rep):
                if rep.count >= 2 && rep[1] == 0 {
                    fin(.success(()))
                } else {
                    fin(.failure(ErreurGoPro.refus(quoi)))
                }
            case .failure(let e):
                fin(.failure(e))
            }
        }
    }

    private func envoyer(_ message: [UInt8], sur uuid: CBUUID, delai: TimeInterval = 5,
                         fin: @escaping (Result<[UInt8], Error>) -> Void) {
        guard let camera, camera.state == .connected, let carac = caracs[uuid], let id = message.first else {
            fin(.failure(ErreurGoPro.pasConnectee))
            return
        }
        let cle = "\(UUIDGoPro.reponse(pour: uuid).uuidString)-\(id)"
        jeton += 1
        let monJeton = jeton
        attentes.removeValue(forKey: cle)?.fin(.failure(ErreurGoPro.delai("commande remplacée")))
        attentes[cle] = Attente(jeton: monJeton, fin: fin)
        for paquet in Self.paquets(message) {
            camera.writeValue(Data(paquet), for: carac, type: .withResponse)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delai) { [weak self] in
            guard let self, let a = self.attentes[cle], a.jeton == monJeton else { return }
            self.attentes.removeValue(forKey: cle)
            a.fin(.failure(ErreurGoPro.delai(String(format: "0x%02X", id))))
        }
    }

    private func lire(_ uuid: CBUUID, fin: @escaping (Result<Data, Error>) -> Void) {
        guard let camera, camera.state == .connected, let carac = caracs[uuid] else {
            fin(.failure(ErreurGoPro.pasConnectee))
            return
        }
        lectures[uuid] = fin
        camera.readValue(for: carac)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if let f = self?.lectures.removeValue(forKey: uuid) { f(.failure(ErreurGoPro.delai("lecture"))) }
        }
    }

    /// Découpe un message en paquets BLE de 20 octets (en-têtes Open GoPro).
    static func paquets(_ m: [UInt8]) -> [[UInt8]] {
        if m.count <= 19 { return [[UInt8(m.count)] + m] }
        let n = m.count
        var res: [[UInt8]] = []
        var premier: [UInt8] = [0x20 | UInt8((n >> 8) & 0x1F), UInt8(n & 0xFF)]
        var i = min(18, n)
        premier += Array(m[0..<i])
        res.append(premier)
        var compteur: UInt8 = 0
        while i < n {
            let j = min(i + 19, n)
            res.append([0x80 | (compteur & 0x0F)] + Array(m[i..<j]))
            compteur &+= 1
            i = j
        }
        return res
    }

    /// Rassemble les paquets reçus ; appelle l'attente correspondante quand le message est complet.
    private func recevoir(_ p: [UInt8], de uuid: CBUUID) {
        guard let entete = p.first else { return }
        if entete & 0x80 != 0 {
            guard var t = tampons[uuid] else { return }
            t.donnees += p.dropFirst()
            tampons[uuid] = t
        } else {
            switch (entete >> 5) & 0x03 {
            case 0:
                tampons[uuid] = Tampon(attendu: Int(entete & 0x1F), donnees: Array(p.dropFirst()))
            case 1:
                guard p.count >= 2 else { return }
                tampons[uuid] = Tampon(attendu: (Int(entete & 0x1F) << 8) | Int(p[1]), donnees: Array(p.dropFirst(2)))
            default:
                guard p.count >= 3 else { return }
                tampons[uuid] = Tampon(attendu: (Int(p[1]) << 8) | Int(p[2]), donnees: Array(p.dropFirst(3)))
            }
        }
        guard let t = tampons[uuid], t.donnees.count >= t.attendu else { return }
        tampons[uuid] = nil
        let message = Array(t.donnees.prefix(t.attendu))
        guard let id = message.first else { return }
        if let a = attentes.removeValue(forKey: "\(uuid.uuidString)-\(id)") {
            a.fin(.success(message))
        }
    }
}

// MARK: - CoreBluetooth

extension GoProBLE: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if connexionDemandee && etat != .pret { demarrerConnexion() }
        case .poweredOff:
            toutArreter(.bluetoothCoupe)
        case .unauthorized:
            etat = .nonAutorise
        case .unsupported:
            etat = .erreur("Pas de Bluetooth sur cet appareil.")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard etat == .recherche else { return }
        relier(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        caracs.removeAll()
        peripheral.discoverServices([UUIDGoPro.serviceControle, UUIDGoPro.serviceWiFi])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        toutArreter(.erreur("Connexion impossible. Touche Connecter pour réessayer."))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        toutArreter(connexionDemandee ? .erreur("Bluetooth de la GoPro perdu. Touche Connecter.") : .inactif)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        guard error == nil, !services.isEmpty else {
            toutArreter(.erreur("Ce n'est pas une GoPro compatible (services introuvables)."))
            return
        }
        servicesRestants = services.count
        for s in services { peripheral.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            caracs[c.uuid] = c
            if UUIDGoPro.notifications.contains(c.uuid) && (c.properties.contains(.notify) || c.properties.contains(.indicate)) {
                abonnementsRestants.insert(c.uuid)
                // Le premier abonnement déclenche la demande d'appairage d'iOS si besoin.
                peripheral.setNotifyValue(true, for: c)
            }
        }
        servicesRestants -= 1
        if servicesRestants <= 0 && abonnementsRestants.isEmpty { preparer() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil {
            toutArreter(.erreur("Appairage refusé. Mets la GoPro en mode appairage, puis touche Connecter."))
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        abonnementsRestants.remove(characteristic.uuid)
        if servicesRestants <= 0 && abonnementsRestants.isEmpty && etat == .connexion { preparer() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        if let lecture = lectures.removeValue(forKey: uuid) {
            if let error {
                lecture(.failure(error))
            } else {
                lecture(.success(characteristic.value ?? Data()))
            }
            return
        }
        guard error == nil, let valeur = characteristic.value, !valeur.isEmpty else { return }
        recevoir([UInt8](valeur), de: uuid)
    }
}

// MARK: - Versions async (pour la séance)

extension GoProBLE {
    private func attendre<T>(_ action: @escaping (@escaping (Result<T, Error>) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { (suite: CheckedContinuation<T, Error>) in
            DispatchQueue.main.async {
                action { suite.resume(with: $0) }
            }
        }
    }

    func lancerEnregistrement() async throws {
        let action: (@escaping (Result<Void, Error>) -> Void) -> Void = { fin in self.demarrerEnregistrement(fin: fin) }
        try await attendre(action)
    }

    func stopperEnregistrement() async throws {
        let action: (@escaping (Result<Void, Error>) -> Void) -> Void = { fin in self.arreterEnregistrement(fin: fin) }
        try await attendre(action)
    }

    func modeVideo() async throws {
        let action: (@escaping (Result<Void, Error>) -> Void) -> Void = { fin in self.passerEnVideo(fin: fin) }
        try await attendre(action)
    }
}
