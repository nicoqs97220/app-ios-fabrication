import AVFoundation
import SwiftUI
import UIKit

/// Caméra arrière de l'iPhone en 1080p à la cadence la plus haute possible (240 i/s sur la plupart des iPhone),
/// pour tester sans GoPro ou la remplacer.
final class CameraIPhone: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published private(set) var cadence: Double = 0

    private let sortieFichier = AVCaptureMovieFileOutput()
    private let file = DispatchQueue(label: "booth360.camera")
    private var configuree = false
    private var fin: ((Result<URL, Error>) -> Void)?

    func preparer(cadenceVoulue: Double, avant: Bool = false) async throws {
        let autorise = await AVCaptureDevice.requestAccess(for: .video)
        guard autorise else {
            throw ErreurMontage.message("Autorise la caméra : Réglages › \(Marque.app) › Appareil photo.")
        }
        let obtenue: Double = try await withCheckedThrowingContinuation { (suite: CheckedContinuation<Double, Error>) in
            file.async {
                do {
                    suite.resume(returning: try self.configurer(cadenceVoulue: cadenceVoulue, avant: avant))
                } catch {
                    suite.resume(throwing: error)
                }
            }
        }
        await MainActor.run { self.cadence = obtenue }
    }

    private var cadenceActive: Double = 0

    private func configurer(cadenceVoulue: Double, avant: Bool) throws -> Double {
        if !configuree {
            guard let appareil = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: avant ? .front : .back) else {
                throw ErreurMontage.message(avant ? "Caméra avant introuvable." : "Caméra arrière introuvable.")
            }
            let entree = try AVCaptureDeviceInput(device: appareil)
            session.beginConfiguration()
            guard session.canAddInput(entree), session.canAddOutput(sortieFichier) else {
                session.commitConfiguration()
                throw ErreurMontage.message("Caméra indisponible.")
            }
            session.addInput(entree)
            session.addOutput(sortieFichier)
            session.commitConfiguration()

            // Format 1920x1080 avec la plus haute cadence (sans dépasser la cadence voulue).
            var meilleur: (format: AVCaptureDevice.Format, plage: AVFrameRateRange)?
            for format in appareil.formats {
                let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                guard d.width == 1920, d.height == 1080 else { continue }
                for plage in format.videoSupportedFrameRateRanges where plage.maxFrameRate <= cadenceVoulue + 1 {
                    if meilleur == nil || plage.maxFrameRate > meilleur!.plage.maxFrameRate {
                        meilleur = (format: format, plage: plage)
                    }
                }
            }
            if let choix = meilleur {
                try appareil.lockForConfiguration()
                appareil.activeFormat = choix.format
                appareil.activeVideoMinFrameDuration = choix.plage.minFrameDuration
                appareil.activeVideoMaxFrameDuration = choix.plage.minFrameDuration
                appareil.unlockForConfiguration()
                cadenceActive = choix.plage.maxFrameRate
            } else {
                cadenceActive = 30
            }
            if let connexion = sortieFichier.connection(with: .video), connexion.isVideoOrientationSupported {
                connexion.videoOrientation = .portrait
            }
            configuree = true
        }
        if !session.isRunning { session.startRunning() }
        return cadenceActive
    }

    func demarrerEnregistrement(duree: Double, vers url: URL, fin: @escaping (Result<URL, Error>) -> Void) {
        file.async {
            try? FileManager.default.removeItem(at: url)
            self.fin = fin
            self.sortieFichier.startRecording(to: url, recordingDelegate: self)
            self.file.asyncAfter(deadline: .now() + duree) {
                if self.sortieFichier.isRecording { self.sortieFichier.stopRecording() }
            }
        }
    }

    func enregistrer(duree: Double, vers url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (suite: CheckedContinuation<URL, Error>) in
            demarrerEnregistrement(duree: duree, vers: url) { suite.resume(with: $0) }
        }
    }

    func arreter() {
        file.async {
            if self.sortieFichier.isRecording { self.sortieFichier.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
}

extension CameraIPhone: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        var reussi = true
        if let e = error as NSError? {
            reussi = (e.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
        }
        let rappel = fin
        fin = nil
        if reussi {
            rappel?(.success(outputFileURL))
        } else {
            rappel?(.failure(error ?? ErreurMontage.message("Enregistrement interrompu.")))
        }
    }
}

/// Aperçu plein écran de la caméra.
struct ApercuCamera: UIViewRepresentable {
    let session: AVCaptureSession

    final class Vue: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var couche: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Vue {
        let v = Vue()
        v.couche.session = session
        v.couche.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: Vue, context: Context) {}
}
