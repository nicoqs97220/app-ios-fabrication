@file:OptIn(androidx.compose.ui.test.ExperimentalTestApi::class, kotlinx.coroutines.ExperimentalCoroutinesApi::class)

package fr.fwi360.monphotobooth

import android.Manifest
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.ParcelFileDescriptor
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Parcours complet comme un client, sur l'émulateur et la galerie d'essai (jamais la vraie). */
@RunWith(AndroidJUnit4::class)
class ParcoursTest {
    @get:Rule(order = 0) val permis: GrantPermissionRule = GrantPermissionRule.grant(Manifest.permission.CAMERA)
    @get:Rule(order = 1) val r = if (InstrumentationRegistry.getArguments().getString("fil") == "libre") createAndroidComposeRule<MainActivity>()
        // Comme sur un vrai téléphone : après une lecture en arrière-plan, l'affichage reprend sur le fil principal.
        else createAndroidComposeRule<MainActivity>(kotlinx.coroutines.test.StandardTestDispatcher())

    companion object {
        // Au moment d'un plantage : ce que fait chaque fil d'exécution, dans le journal.
        init { val d = Thread.getDefaultUncaughtExceptionHandler(); Thread.setDefaultUncaughtExceptionHandler { t, x ->
            for ((f, p) in Thread.getAllStackTraces()) if (p.any { it.className.contains("compose") || it.className.contains("fwi360") }) android.util.Log.e("MPP", "FIL ${f.name}\n" + p.take(60).joinToString("\n"))
            d?.uncaughtException(t, x) } }
    }
    private val inst = InstrumentationRegistry.getInstrumentation()
    private fun sh(c: String) = ParcelFileDescriptor.AutoCloseInputStream(inst.uiAutomation.executeShellCommand(c)).use { it.readBytes() }
    private fun vue(n: String) { Thread.sleep(700); sh("mkdir -p /sdcard/Download/vues"); sh("screencap -p /sdcard/Download/vues/$n.png") }
    private fun jusqua(ms: Long, f: () -> Boolean) = try { r.waitUntil(ms, f) } catch (x: Throwable) { vue("ECHEC"); throw x }
    private fun attendre(t: String, ms: Long = 20000) = jusqua(ms) { r.onAllNodesWithText(t, substring = true).fetchSemanticsNodes().isNotEmpty() }
    private fun declencheur() = jusqua(40000) { r.onAllNodes(hasTestTag("declencher") and isEnabled()).fetchSemanticsNodes().isNotEmpty() }
    private fun toucher(t: String) { r.onNodeWithText(t).performScrollTo().performClick() }
    private fun ecrire(champ: String, t: String) { r.onNodeWithTag(champ).performScrollTo().performTextReplacement(t); r.waitForIdle(); Thread.sleep(400) }

    @Test fun parcours() {
        runBlocking { Compte.supprimer() }
        attendre("Préparer mon premier événement"); vue("01-accueil")
        toucher("Préparer mon premier événement"); attendre("Créer mon compte")
        ecrire("Ton nom", "Léa Essai"); ecrire("Adresse mail", "essai@example.com"); vue("02-inscription")
        toucher("Créer mon compte"); attendre("Ton compte est prêt"); vue("03-compte-pret"); toucher("Continuer")
        attendre("Nouvel événement"); ecrire("Nom de l'événement", "Anniversaire de Léa")
        toucher("Boomerang"); toucher("GIF"); toucher("Bandelette 3"); toucher("Tropical"); ecrire("Texte sur la photo", "Léa a 30 ans"); ecrire("Deuxième ligne", "28 décembre 2026")
        r.onNodeWithText("Nom de l'événement").performScrollTo(); vue("04-formulaire")
        toucher("Couleur"); toucher("Moyen"); vue("05-retouche")
        ecrire("Facultatif", "50"); toucher("Ajouter une question"); ecrire("Question 1", "Un mot pour Léa ?"); vue("06-question")
        toucher("Enregistrer"); attendre("Lancer le photobooth"); attendre("Il reste 50 photos sur 50"); vue("07-evenement")
        // Sans durée en cours : la démo, qui ne garde rien.
        for ((t, n) in listOf("Photo" to "07b-demo-photo", "Boomerang" to "07c-demo-boomerang")) {
            if (t == "Photo") toucher("Essayer en démo, gratuitement") else toucher("Refaire une démo")
            declencheur(); r.onNodeWithText(t).performClick(); r.onNodeWithTag("declencher").performClick(); attendre("Préparez-vous", 5000); if (t == "Photo") vue("07a-preparez-vous")
            attendre("C'était une démo", 120000); attendre("reste en ligne 24 heures", 30000); vue(n); assertTrue(Stock.evenements.single().fichiers.isEmpty())
            val d = java.net.URL("${BuildConfig.SERVEUR}/v/demo/1.jpg").readBytes(); File(inst.targetContext.cacheDir, "$n.jpg").also { it.writeBytes(d); copier(it) }
            BitmapFactory.decodeByteArray(d, 0, d.size).let { assertTrue("démo trop grande : ${it.width}×${it.height}", maxOf(it.width, it.height) <= 660) }
        }
        toucher("Terminer"); assertEquals(2, Compte.demos)
        java.net.URL("${BuildConfig.SERVEUR}/fin/${System.currentTimeMillis() + 5 * 3600_000}").readText(); runBlocking { Compte.synchroniser() }; attendre("Il te reste 5 h"); vue("07d-temps-restant")
        toucher("Diaporama sur une télé ou un ordinateur"); attendre("Envoie-toi le lien"); vue("07e-tele"); r.onNodeWithContentDescription("Retour").performClick(); attendre("Lancer le photobooth")
        toucher("Lancer le photobooth"); declencheur()
        Thread.sleep(4000); vue("08-photobooth"); r.onNodeWithTag("declencher").performClick()
        attendre("Avant de récupérer ton souvenir", 90000); ecrire("Ta réponse", "Joyeux anniversaire !"); vue("09-questionnaire"); toucher("Valider")
        attendre("C'est en ligne", 60000); vue("10-resultat")
        val e = Stock.evenements.single(); val f = e.photos.single()
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }; BitmapFactory.decodeFile(f.path, o)
        assertEquals(600, o.outWidth); assertEquals(1800, o.outHeight)
        assertEquals("image en ligne différente", f.length().toInt(), java.net.URL(Envois.lien(e, f)).readBytes().size)
        assertFalse("réglages pas en ligne", Stock.aEnvoyer(e)); assertEquals(1, Stock.reponses(e).length())
        r.onNodeWithText("Suivant").performClick()
        for ((t, fin) in listOf("Boomerang" to "boomerang.mp4", "GIF" to "gif.gif")) {
            declencheur()
            r.onNodeWithText(t).performClick(); r.onNodeWithTag("declencher").performClick()
            attendre("Passer", 120000); toucher("Passer"); attendre("C'est en ligne", 60000); vue("10-$fin")
            val x = e.fichiers.first { it.name.endsWith(fin) }; copier(x)
            assertEquals(x.length().toInt(), java.net.URL(Envois.lien(e, x)).readBytes().size)
            assertNotNull("vignette de $fin", lireVignette(x, 300))
            if (fin.endsWith("mp4")) android.media.MediaMetadataRetriever().run { setDataSource(x.path)
                val d = extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toLong(); assertTrue("durée $d", d in 9000..11500); release() }
            else assertTrue("GIF immobile", android.graphics.ImageDecoder.decodeDrawable(android.graphics.ImageDecoder.createSource(x)) is android.graphics.drawable.AnimatedImageDrawable)
            r.onNodeWithText("Suivant").performClick()
        }
        declencheur()
        r.onNodeWithContentDescription("Fermer").performClick(); attendre("Il reste 49 photos sur 50"); for (x in e.fichiers) try { jusqua(15000) { r.onAllNodesWithContentDescription(x.name).fetchSemanticsNodes().isNotEmpty() } } catch (y: Throwable) { throw AssertionError("vignette absente : ${x.name} ; fichiers ${e.fichiers.map { it.name }} ; à l'écran ${r.onAllNodesWithTag("vignette").fetchSemanticsNodes().size} ; relue ${lireVignette(x, 300)?.width} ; ${r.onAllNodesWithTag("vignette").fetchSemanticsNodes().map { it.config.toString() + it.boundsInRoot }}", y) }; vue("11-apres")
        r.onAllNodesWithTag("vignette")[2].performScrollTo().performClick(); attendre("Retirer"); toucher("Retirer"); attendre("Oui, retirer"); r.onNodeWithText("Oui, retirer").performClick()
        attendre("Lancer le photobooth"); assertTrue(Stock.evenements.single().photos.isEmpty())
    }

    /** QR code de connexion, 3e appareil, message à 360 FWI. */
    @Test fun connexion() {
        runBlocking { Compte.supprimer() }
        val k = "essai1." + "a2".repeat(12)
        inst.targetContext.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("monphotobooth://acces/$k")).setPackage(inst.targetContext.packageName).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
        attendre("QR code lu"); vue("20-connexion-qr"); toucher("Me connecter"); attendre("Contact et assistance"); vue("20b-accueil")
        r.onNodeWithContentDescription("Mon compte").performClick(); attendre("1 appareil sur 2"); r.onNodeWithText("Contact et assistance").performScrollTo(); vue("21-mon-compte")
        assertEquals(k, Compte.codeQr(lireQr(qr(Compte.qr))!!))
        toucher("Contact et assistance"); ecrire("Que s'est-il passé ?", "Essai de message"); toucher("Envoyer à 360 FWI"); attendre("Message envoyé"); vue("22-contact")
        assertTrue(java.net.URL("${BuildConfig.SERVEUR}/messages").readText().contains("Essai de message"))
        r.onNodeWithContentDescription("Retour").performClick(); attendre("Mon QR code"); r.onNodeWithContentDescription("Retour").performClick()
        runBlocking { Compte.supprimer() }
        r.onNodeWithContentDescription("Mon compte").performClick(); toucher("J'ai un compte"); ecrire("Identifiant", "plein"); ecrire("Mot de passe", "x"); toucher("Me connecter")
        attendre("Déjà 2 appareils"); vue("23-troisieme-appareil"); r.onNodeWithText("Annuler").performClick(); assertFalse(Compte.inscrit)
        val t = 1_000_000_000_000L
        assertEquals(listOf("Il te reste 5 h 15", "Il te reste 25 min", "Il te reste 3 jours et 2 h", "Ton accès est terminé"), listOf(315L, 25L, 3 * 1440 + 125L, 0L).map { texteReste(t + it * 60000, t) })
    }

    /** Tous les formats, puis le fond et le filtre beauté sur une vraie photo de personnes. */
    @Test fun formatsEtRetouches() {
        val c = inst.targetContext; val d = File(c.filesDir, "essai").apply { mkdirs() }; val gens = inst.context.assets.open("gens.jpg").readBytes()
        for (f in Format.entries) {
            val s = File(d, "${f.cle}.jpg"); Dessin.composer(List(f.poses) { gens }, Style(f, Decor.modeles[5].second.copy(texte = "Léa & Marc", sousTexte = "28 décembre 2026")), s)
            val b = BitmapFactory.decodeFile(s.path); assertEquals(f.l, b.width); assertEquals(f.h, b.height); copier(s)
        }
        for ((n, s) in listOf("fond-couleur" to Style(Format.V10X15, fondDerriere = "couleur", couleurDerriere = "#0F6B5C"), "fond-flou" to Style(Format.V10X15, fondDerriere = "flou"), "beaute-fort" to Style(Format.V10X15, beaute = 3), "sans" to Style(Format.V10X15))) {
            val f = File(d, "$n.jpg"); val m = Dessin.composer(listOf(gens), s, f); copier(f); assertEquals("$n : $m", 0, m.size)
        }
        fun px(n: String): Bitmap = BitmapFactory.decodeFile(File(d, "$n.jpg").path)
        val coin = px("fond-couleur").getPixel(12, 12); assertTrue("coin pas vert : ${Integer.toHexString(coin)}", (coin shr 8 and 255) > (coin shr 16 and 255) + 40)
        assertNotEquals(px("sans").getPixel(12, 12), coin)
    }
    private fun copier(f: File) { sh("mkdir -p /sdcard/Download/vues"); val t = File(inst.targetContext.getExternalFilesDir(null), f.name); f.copyTo(t, true); sh("cp ${t.path} /sdcard/Download/vues/${f.name}") }
}
