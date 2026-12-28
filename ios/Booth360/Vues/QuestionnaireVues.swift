import SwiftUI

/// Questions de l'événement, dans le formulaire.
struct SectionQuestions: View {
    @Binding var questions: [Question]

    var body: some View {
        Section {
            ForEach($questions) { $q in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("Ta question", text: $q.texte, axis: .vertical).font(.headline)
                        Button { questions.removeAll { $0.id == q.id } } label: { Image(systemName: "trash").foregroundColor(.red) }
                            .buttonStyle(.borderless).accessibilityLabel("Supprimer la question")
                    }
                    Picker("Réponse", selection: $q.genre) { ForEach(Question.Genre.allCases) { Text($0.titre).tag($0) } }
                    if q.genre == .choix { ChampChoix(choix: $q.choix) }
                    Toggle("Réponse obligatoire", isOn: $q.obligatoire)
                    if !q.valable {
                        Text(q.genre == .choix ? "Écris la question et au moins deux réponses : sinon elle n'est pas posée." : "Écris la question : sinon elle n'est pas posée.")
                            .font(.footnote).foregroundColor(.orange)
                    }
                }
                .padding(.vertical, 4)
            }
            if questions.count < Question.maximum {
                Button { questions.append(Question()) } label: { Label("Ajouter une question", systemImage: "plus.circle") }
            }
        } header: {
            Text("Questionnaire pour les invités")
        } footer: {
            Text("Facultatif. Les questions s'affichent après la photo ou la vidéo, avant le QR code. Les réponses restent sur cet \(Appareil.nom) : tu les retrouves dans l'événement.")
        }
    }
}

private struct ChampChoix: View {
    @Binding var choix: [String]
    @State var texte = ""

    var body: some View {
        TextField("Réponses séparées par des virgules", text: $texte, axis: .vertical)
            .onAppear { texte = choix.joined(separator: ", ") }
            .onChange(of: texte) { t in choix = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    }
}

/// Questionnaire rempli par l'invité, plein écran, avant de récupérer sa photo.
struct QuestionnaireView: View {
    let questions: [Question]
    let fichier: String
    let dossier: URL
    let fini: () -> Void

    @State var reponses: [String: String] = [:]
    @State var erreur: String?

    private var complet: Bool { questions.allSatisfy { $0.accepte(reponses[$0.id] ?? "") } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Avant de récupérer ton souvenir").font(.largeTitle.bold()).padding(.top, 40)
                ForEach(questions) { q in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(q.texte + (q.obligatoire ? " *" : "")).font(.title3.bold())
                        champ(q)
                    }
                }
                if let erreur { Text(erreur).foregroundColor(.red) }
                Button(action: valider) { Text("Valider").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 54) }
                    .buttonStyle(.borderedProminent).disabled(!complet)
                if !questions.contains(where: \.obligatoire) {
                    Button(action: fini) { Text("Passer").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered)
                }
                Text("Tes réponses sont pour l'organisateur de l'événement." + (questions.contains(where: \.obligatoire) ? " * Réponse obligatoire." : ""))
                    .font(.footnote).foregroundColor(.secondary)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func lien(_ q: Question) -> Binding<String> { Binding(get: { reponses[q.id] ?? "" }, set: { reponses[q.id] = $0 }) }

    @ViewBuilder private func champ(_ q: Question) -> some View {
        switch q.genre {
        case .texte:
            TextField("Ta réponse", text: lien(q), axis: .vertical).textFieldStyle(.roundedBorder)
        case .mail:
            TextField("nom@exemple.com", text: lien(q)).textFieldStyle(.roundedBorder)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
        case .telephone:
            TextField("0696 12 34 56", text: lien(q)).textFieldStyle(.roundedBorder).keyboardType(.phonePad)
        case .note:
            HStack(spacing: 14) {
                ForEach(1...5, id: \.self) { n in
                    Button { reponses[q.id] = String(n) } label: {
                        Image(systemName: n <= (Int(reponses[q.id] ?? "") ?? 0) ? "star.fill" : "star").font(.largeTitle).foregroundColor(.yellow)
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(n) sur 5")
                }
            }
        case .choix:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(q.choix, id: \.self) { c in
                    Button { reponses[q.id] = c } label: { Text(c).frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(.bordered).tint(reponses[q.id] == c ? .green : .gray)
                }
            }
        }
    }

    private func valider() {
        let l = questions.map { ReponseInvite.Ligne(question: $0.texte, reponse: (reponses[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) }
        if l.contains(where: { !$0.reponse.isEmpty }) {
            do { try Reponses.ajouter(ReponseInvite(fichier: fichier, lignes: l), dossier) } catch {
                erreur = "Réponses non enregistrées : \(error.localizedDescription)"
                return
            }
        }
        fini()
    }
}

/// Réponses reçues, pour l'administrateur : lecture, tableau à envoyer, effacement.
struct ReponsesView: View {
    @Environment(\.dismiss) var fermer
    let evenement: EvenementLocal
    @State var liste: [ReponseInvite] = []
    @State var tableau: URL?
    @State var confirmer = false

    var body: some View {
        NavigationStack {
            List {
                if liste.isEmpty { Text("Pas encore de réponse.").foregroundColor(.secondary) }
                if let tableau {
                    ShareLink(item: tableau) { Label("Envoyer le tableau (Excel, Numbers)", systemImage: "square.and.arrow.up") }
                }
                ForEach(liste.reversed()) { r in
                    Section(r.date.formatted(date: .abbreviated, time: .shortened)) {
                        ForEach(Array(r.lignes.enumerated()), id: \.offset) { _, x in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.question).font(.footnote).foregroundColor(.secondary)
                                Text(x.reponse.isEmpty ? "Sans réponse" : x.reponse)
                            }
                        }
                    }
                }
                if !liste.isEmpty { Button("Effacer toutes les réponses", role: .destructive) { confirmer = true } }
            }
            .navigationTitle("Réponses (\(liste.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { fermer() } } }
            .confirmationDialog("Effacer les réponses des invités ?", isPresented: $confirmer, titleVisibility: .visible) {
                Button("Oui, effacer", role: .destructive) { Reponses.effacer(evenement.dossier); charger() }
                Button("Non", role: .cancel) {}
            } message: { Text("Elles ne pourront pas être récupérées.") }
        }
        .onAppear(perform: charger)
    }

    private func charger() {
        liste = Reponses.lire(evenement.dossier)
        tableau = liste.isEmpty ? nil : Reponses.exporter(evenement.dossier, nom: evenement.reglages.nom)
    }
}
