import SwiftUI
import AVFoundation

/// Choix du passage de la musique : l'onde du son sur toute sa longueur, une fenêtre de la
/// durée de la vidéo finale à faire glisser, et « Écouter le passage » pour vérifier.
/// Le départ choisi est enregistré dans musique.debut_s (le montage le lit déjà).
struct SelecteurPassage: View {
    let url: URL
    let dureeVoulue: Double
    @Binding var debut: Double
    /// Durée du son, connue une fois le son lu (0 avant).
    @Binding var dureeSon: Double

    @State private var pics: [Float] = []
    @State private var duree: Double = 0
    @State private var debutGlisse: Double?
    @State private var lecteur: AVAudioPlayer?
    @State private var arret: Timer?
    @State private var enLecture = false
    @State private var tete: Double?          // position de la barre blanche pendant l'écoute
    @State private var relancerApres = false

    private var longueur: Double { duree > 0 ? min(dureeVoulue, duree) : dureeVoulue }
    private var debutMax: Double { max(0, duree - longueur) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if duree <= 0 {
                HStack { ProgressView(); Text("Lecture du son…").foregroundColor(.secondary) }
                    .frame(height: 64)
            } else {
                GeometryReader { geo in
                    let l = geo.size.width
                    ZStack(alignment: .leading) {
                        onde(largeur: l)
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.accentColor.opacity(0.18))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2))
                            .frame(width: max(8, l * longueur / duree))
                            .offset(x: l * debut / duree)
                        if let tete {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.white)
                                .shadow(color: .black.opacity(0.6), radius: 2)
                                .frame(width: 3, height: 72)
                                .offset(x: l * tete / duree - 1.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { g in
                                if debutGlisse == nil { debutGlisse = debut; relancerApres = enLecture; arreter() }
                                let d = (debutGlisse ?? 0) + Double(g.translation.width / l) * duree
                                debut = min(debutMax, max(0, d))
                            }
                            .onEnded { _ in
                                debutGlisse = nil
                                debut = (debut * 2).rounded() / 2   // demi-seconde près
                                if relancerApres { relancerApres = false; ecouter() }   // repart du nouveau début
                            }
                    )
                }
                .frame(height: 64)
                HStack {
                    Text("0 s")
                    Spacer()
                    Text(String(format: "%.0f s", duree))
                }
                .font(.caption2).foregroundColor(.secondary)
                Text(String(format: "Passage gardé : du %.1f s au %.1f s", debut, debut + longueur))
                    .font(.subheadline).monospacedDigit()
                Button {
                    enLecture ? arreter() : ecouter()
                } label: {
                    Label(enLecture ? "Arrêter l'écoute" : "Écouter le passage choisi",
                          systemImage: enLecture ? "stop.fill" : "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                if duree < dureeVoulue - 0.05 {
                    Text(String(format: "Ce son dure %.0f s, la vidéo finale %.0f s : il ne couvre pas toute la vidéo. Si tu le gardes, il sera répété en boucle.", duree, dureeVoulue.rounded(.up)))
                        .font(.footnote.bold()).foregroundColor(.red)
                }
            }
        }
        .padding(.vertical, 4)
        .task(id: url) { await analyser() }
        .onChange(of: dureeVoulue) { _ in debut = min(debut, debutMax) }
        .onDisappear { arreter() }
    }

    private func onde(largeur: CGFloat) -> some View {
        let n = max(1, pics.count)
        let pas = largeur / CGFloat(n)
        return Canvas { ctx, taille in
            for (i, p) in pics.enumerated() {
                let h = max(2, CGFloat(p) * taille.height * 0.95)
                let r = CGRect(x: CGFloat(i) * pas, y: (taille.height - h) / 2, width: max(1, pas * 0.6), height: h)
                ctx.fill(Path(r), with: .color(.secondary.opacity(0.6)))
            }
        }
    }

    private func ecouter() {
        arreter()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.currentTime = debut
            p.play()
            lecteur = p
            enLecture = true
            tete = debut
            let fin = debut + longueur
            arret = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                guard let l = lecteur else { return }
                if !l.isPlaying || l.currentTime >= fin { arreter(); return }
                tete = l.currentTime
            }
        } catch {
            enLecture = false
        }
    }

    private func arreter() {
        arret?.invalidate()
        arret = nil
        lecteur?.stop()
        lecteur = nil
        enLecture = false
        tete = nil
    }

    /// Lit tout le son une fois pour dessiner l'onde (environ 150 barres).
    private func analyser() async {
        let url = self.url
        let resultat = await Task.detached(priority: .userInitiated) { () -> (Double, [Float]) in
            let asset = AVURLAsset(url: url)
            let d = CMTimeGetSeconds(asset.duration)
            guard d.isFinite, d > 0,
                  let piste = asset.tracks(withMediaType: .audio).first,
                  let lecteur = try? AVAssetReader(asset: asset) else { return (0, []) }
            let sortie = AVAssetReaderTrackOutput(track: piste, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 8000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            lecteur.add(sortie)
            guard lecteur.startReading() else { return (d, []) }
            let nbBarres = 150
            let parBarre = max(1, Int(d * 8000) / nbBarres)
            var pics: [Float] = []
            var maxi: Int16 = 0
            var compte = 0
            while let tampon = sortie.copyNextSampleBuffer(), let bloc = CMSampleBufferGetDataBuffer(tampon) {
                var longueur = 0
                var ptr: UnsafeMutablePointer<Int8>?
                CMBlockBufferGetDataPointer(bloc, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &longueur, dataPointerOut: &ptr)
                guard let ptr else { continue }
                let nb = longueur / 2
                ptr.withMemoryRebound(to: Int16.self, capacity: nb) { e in
                    for i in 0..<nb {
                        let v = e[i] == Int16.min ? Int16.max : abs(e[i])
                        if v > maxi { maxi = v }
                        compte += 1
                        if compte >= parBarre {
                            pics.append(Float(maxi) / Float(Int16.max))
                            maxi = 0
                            compte = 0
                        }
                    }
                }
            }
            let plus = pics.max() ?? 1
            return (d, plus > 0 ? pics.map { $0 / plus } : pics)
        }.value
        duree = resultat.0
        dureeSon = resultat.0
        pics = resultat.1
        debut = min(debut, debutMax)
    }
}

extension PlanMontage {
    /// Durée de la vidéo finale pour une prise de cette durée (aller + retour si boomerang).
    static func dureeFinale(_ m: ReglagesMontage, dureePrise: Double) -> Double {
        guard let plan = try? segments(m, dureeSource: dureePrise) else { return dureePrise }
        let aller = plan.segments.reduce(0) { $0 + ($1.fin - $1.debut) / $1.vitesse }
        return (m.boomerang ? aller * 2 : aller) * Double(max(1, m.repetitions))
    }
}
