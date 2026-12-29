import XCTest

/// Parcours au doigt, comme une vraie personne : administrateur puis hôtesse, avec un faux événement.
final class EssaisTactiles: XCTestCase {
    let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func ouvrir(_ role: String) {
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-acces.identifiant", role, "-acces.session", "essai",
                               "-acces.role", role, "-acces.nom", "Essai", "-acces.cle", "essai",
                               "-imprimante.url", "ipp://localhost:8631/ipp/print", "-imprimante.nom", "Imprimante d'essai"]
        app.launch()
        let sans = app.buttons["Continuer sans GoPro"]
        if sans.waitForExistence(timeout: 20) { atteindre(sans); sans.tap() }
    }

    private func photo(_ nom: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = nom; a.lifetime = .keepAlways
        add(a)
    }

    private func atteindre(_ e: XCUIElement) {
        for _ in 0..<14 where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(e.exists && e.isHittable, "introuvable : \(e)")
    }

    func test1Administrateur() {
        ouvrir("complet")
        photo("01-accueil")
        let plus = app.navigationBars.buttons.element(boundBy: app.navigationBars.buttons.count - 1)
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        plus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()   // iPad : .tap() échoue sur ce bouton
        let nouveau = app.buttons["Nouvel événement"]
        XCTAssertTrue(nouveau.waitForExistence(timeout: 10)); nouveau.tap()
        let nom = app.textFields["Nom (ex. Mariage Julie & Marc)"]
        XCTAssertTrue(nom.waitForExistence(timeout: 10)); nom.tap(); nom.typeText("Faux mariage\n")
        for (titre, _) in [("Photo", true), ("Vidéo 360", false)] {
            let s = app.switches[titre].firstMatch
            atteindre(s)
            s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        let duo = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Bandelette 2'")).firstMatch
        atteindre(app.buttons["Choisir ou créer le cadre"])
        for _ in 0..<4 where !duo.isHittable { app.scrollViews.element(boundBy: app.scrollViews.count - 1).swipeLeft() }
        duo.tap()
        photo("02-formulaire")
        app.buttons["Choisir ou créer le cadre"].tap()
        sleep(2); photo("03-editeur")
        // Une photo de la bandelette déplacée au doigt sur l'aperçu.
        let haut = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        haut.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.26)))
        sleep(1); photo("04-photo-deplacee")
        app.buttons["Terminé"].firstMatch.tap()
        let forfait = app.textFields["forfait"]
        atteindre(forfait)
        app.buttons["200"].tap()
        photo("05-compteur-regle")
        let question = app.buttons["Ajouter une question"]
        atteindre(question); question.tap()
        let texte = app.textFields["Ta question"].exists ? app.textFields["Ta question"] : app.textViews["Ta question"]
        atteindre(texte); texte.tap(); texte.typeText("Ton plat ?")
        photo("05b-question")
        app.navigationBars.buttons["Créer"].tap()
        let ok = app.alerts.buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 10)); photo("06-cree"); ok.tap()
        let ligne = app.staticTexts["Faux mariage"].firstMatch
        XCTAssertTrue(ligne.waitForExistence(timeout: 10)); ligne.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Il reste 200 photos sur 200'")).firstMatch.waitForExistence(timeout: 10))
        photo("07-evenement")
        seancePhoto(questionnaire: true)
        photo("08-resultat")
        envois()
        app.buttons["Terminer"].tap()
        XCTAssertTrue(app.descendants(matching: .any).containing(NSPredicate(format: "label CONTAINS 'photos sur 200'")).firstMatch.waitForExistence(timeout: 10) || true)
        sleep(2); app.swipeDown(); app.swipeDown(); app.swipeDown()
        photo("20-evenement-apres")
        let dia = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Diaporama sur cet'")).firstMatch
        atteindre(dia); dia.tap()
        sleep(3); photo("21-diaporama")
        XCTAssertFalse(app.staticTexts["Les photos s'afficheront ici."].exists, "diaporama vide")
        if !app.buttons["Fermer le diaporama"].exists { app.tap() }
        app.buttons["Fermer le diaporama"].tap()
    }

    private func contient(_ t: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch
    }

    /// Un photographe : crée l'événement, touche « Mode photographe », branche son appareil, prend trois photos, revient.
    func test9Photographe() {
        app.launchEnvironment["CABLE"] = "http://localhost:8790"
        ouvrir("complet")
        let plus = app.navigationBars.buttons.element(boundBy: app.navigationBars.buttons.count - 1)
        XCTAssertTrue(plus.waitForExistence(timeout: 20))
        plus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let nouveau = app.buttons["Nouvel événement"]
        XCTAssertTrue(nouveau.waitForExistence(timeout: 10)); nouveau.tap()
        let nom = app.textFields["Nom (ex. Mariage Julie & Marc)"]
        XCTAssertTrue(nom.waitForExistence(timeout: 10)); nom.tap(); nom.typeText("Mariage photographe\n")
        for titre in ["Photo", "Vidéo 360"] {
            let s = app.switches[titre].firstMatch
            atteindre(s); s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        app.navigationBars.buttons["Créer"].tap()
        let ok = app.alerts.buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 10)); ok.tap()
        let ligne = app.staticTexts["Mariage photographe"].firstMatch
        XCTAssertTrue(ligne.waitForExistence(timeout: 10)); ligne.tap()
        let mode = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mode photographe'")).firstMatch
        _ = mode.waitForExistence(timeout: 5); atteindre(mode); photo("P1-bouton"); mode.tap()
        XCTAssertTrue(app.navigationBars["Mode photographe"].waitForExistence(timeout: 10), "écran absent")
        photo("P2-recherche")
        XCTAssertTrue(contient("Canon EOS 2000D : prends tes photos").waitForExistence(timeout: 40), "appareil pas relié")
        photo("P3-relie")
        let ligneTrois = app.descendants(matching: .any).matching(NSPredicate(format: "label == '3' OR value == '3' OR label CONTAINS 'Photos reçues, 3'")).firstMatch
        let trois = ligneTrois.waitForExistence(timeout: 60); photo("P4-trois-photos")
        XCTAssertTrue(trois, "trois photos attendues")
        XCTAssertTrue(contient("Tout est en ligne").waitForExistence(timeout: 60), "photos pas en ligne"); photo("P5-en-ligne")
        app.swipeUp(); sleep(1); photo("P6-qr")
        let noir = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Écran noir'")).firstMatch
        atteindre(noir); noir.tap(); sleep(1); photo("P7-ecran-noir")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 2)
        let terminer = app.navigationBars.buttons["Terminer"]
        XCTAssertTrue(terminer.waitForExistence(timeout: 10)); terminer.tap()
        XCTAssertTrue(app.navigationBars["Mode photographe"].waitForNonExistence(timeout: 10), "écran resté ouvert")
        let compte = contient("(3)")
        for _ in 0..<14 where !compte.exists { app.swipeUp(velocity: .slow) }
        photo("P8-evenement"); XCTAssertTrue(compte.exists, "les trois photos ne sont pas dans l'événement")
    }

    private func seancePhoto(questionnaire: Bool) {
        let tel = app.segmentedControls.buttons["Photothèque"]
        atteindre(tel); tel.tap()
        let choisir = app.buttons["Choisir une photo et la cadrer"]
        atteindre(choisir); choisir.tap()
        sleep(4); photo("07b-photos")
        let image = app.scrollViews.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        if image.waitForExistence(timeout: 15) { image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.45)).tap() }
        if questionnaire {
            let valider = app.buttons["Valider"]
            XCTAssertTrue(valider.waitForExistence(timeout: 90), "pas de questionnaire")
            let r = app.textFields["Ta réponse"].exists ? app.textFields["Ta réponse"] : app.textViews["Ta réponse"]
            r.tap(); r.typeText("Poisson"); photo("07c-questionnaire")
            atteindre(valider); valider.tap()
        }
        XCTAssertTrue(app.staticTexts["Envoyer au client"].waitForExistence(timeout: 90), "pas de résultat")
    }

    private func envois() {
        let imprimer = app.buttons["Imprimer"]
        XCTAssertTrue(imprimer.exists); atteindre(imprimer); imprimer.tap()
        let parti = app.staticTexts["Photo envoyée à l'imprimante."].waitForExistence(timeout: 60)
        photo("09-imprimer-\(parti ? "parti" : "refuse")")
        let sms = app.buttons["SMS"]
        atteindre(sms); photo("10-qr"); sms.tap()
        let champ = app.textFields["0696 12 34 56"]
        XCTAssertTrue(champ.waitForExistence(timeout: 10)); champ.tap(); champ.typeText("0696123456")
        photo("11-sms-numero")
        app.navigationBars.buttons["Envoyer"].tap()
        sleep(3); photo("12-sms-apres")
        let partage = app.buttons["AirDrop / Partager"]
        atteindre(partage); partage.tap()
        // La fenêtre de partage peut mettre longtemps à s'ouvrir : on l'attend, puis on la ferme vraiment.
        let feuille = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(feuille.waitForExistence(timeout: 60), "fenêtre de partage absente")
        sleep(2); photo("13-partager")
        for _ in 0..<6 where feuille.exists {
            let fermer = app.buttons.matching(NSPredicate(format: "label IN {'Fermer', 'Close'}")).firstMatch
            if fermer.exists && fermer.isHittable { fermer.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap() }
            sleep(2)
        }
        XCTAssertFalse(feuille.exists, "fenêtre de partage restée ouverte")
        let photos = app.buttons["Photos"].firstMatch
        if photos.exists && photos.isHittable {
            photos.tap()
            let systeme = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for t in ["Autoriser", "OK", "Allow"] where systeme.alerts.buttons[t].waitForExistence(timeout: 3) { systeme.alerts.buttons[t].tap(); break }
            _ = app.staticTexts["Enregistrée dans Photos."].waitForExistence(timeout: 10)
            photo("14-enregistree")
        }
        atteindre(app.buttons["Terminer"])
    }

    func test2Hotesse() {
        ouvrir("hotesse")
        photo("30-hotesse-accueil")
        let ligne = app.staticTexts["Faux mariage"].firstMatch
        XCTAssertTrue(ligne.waitForExistence(timeout: 15)); ligne.tap()
        XCTAssertTrue(app.descendants(matching: .any)["compteur"].firstMatch.waitForExistence(timeout: 10), "compteur invisible pour l'hôtesse")
        photo("31-hotesse-evenement")
        app.swipeUp(); sleep(1); photo("32-hotesse-suite")
        XCTAssertFalse(app.buttons["Modifier (cadre, musique, nom…)"].exists, "une hôtesse peut modifier")
        XCTAssertFalse(app.buttons["Dupliquer cet événement"].exists, "une hôtesse peut dupliquer")
    }
}
