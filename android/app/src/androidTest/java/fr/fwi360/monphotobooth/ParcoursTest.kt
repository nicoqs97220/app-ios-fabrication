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
    @get:Rule(order = 1) val r = createAndroidComposeRule<MainActivity>()

    private val inst = InstrumentationRegistry.getInstrumentation()
    private fun sh(c: String) = ParcelFileDescriptor.AutoCloseInputStream(inst.uiAutomation.executeShellCommand(c)).use { it.readBytes() }
    private fun vue(n: String) { Thread.sleep(700); sh("mkdir -p /sdcard/Download/vues"); sh("screencap -p /sdcard/Download/vues/$n.png") }
    private fun jusqua(ms: Long, f: () -> Boolean) = try { r.waitUntil(ms, f) } catch (x: Throwable) { vue("ECHEC"); throw x }
    private fun attendre(t: String, ms: Long = 20000) = jusqua(ms) { r.onAllNodesWithText(t, substring = true).fetchSemanticsNodes().isNotEmpty() }
    private fun declencheur() = jusqua(40000) { r.onAllNodes(hasTestTag("declencher") and isEnabled()).fetchSemanticsNodes().isNotEmpty() }
    private fun toucher(t: String) { r.onNodeWithText(t).performScrollTo().performClick() }
    private fun ecrire(champ: String, t: String) { r.onNodeWithTag(champ).performScrollTo().performTextReplacement(t) }

    @Test fun parcours() {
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
                val d = extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toLong(); assertTrue("durée $d", d in 2000..2500); release() }
            else assertTrue("GIF immobile", android.graphics.ImageDecoder.decodeDrawable(android.graphics.ImageDecoder.createSource(x)) is android.graphics.drawable.AnimatedImageDrawable)
            r.onNodeWithText("Suivant").performClick()
        }
        declencheur()
        r.onNodeWithContentDescription("Fermer").performClick(); attendre("Il reste 49 photos sur 50"); for (x in e.fichiers) jusqua(15000) { r.onAllNodesWithContentDescription(x.name).fetchSemanticsNodes().isNotEmpty() }; vue("11-apres")
        r.onAllNodesWithTag("vignette")[2].performScrollTo().performClick(); attendre("Retirer"); toucher("Retirer"); attendre("Oui, retirer"); r.onNodeWithText("Oui, retirer").performClick()
        attendre("Lancer le photobooth"); assertTrue(Stock.evenements.single().photos.isEmpty())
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
