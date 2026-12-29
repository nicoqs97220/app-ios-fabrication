package fr.fwi360.monphotobooth

import android.graphics.Bitmap
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** « Mode photographe » : l'appareil photo est branché, chaque photo prise part toute seule dans la galerie. */
@Composable
fun PhotographeVue(nav: Navigation, e: Evenement) {
    val c = LocalContext.current
    var recues by rememberSaveable { mutableStateOf(0) }; var derniere by remember { mutableStateOf<Bitmap?>(null) }; var message by remember { mutableStateOf<String?>(null) }
    val unePose = e.style.format.poses == 1
    var avecCadre by rememberSaveable { mutableStateOf(false) }; val cadre by rememberUpdatedState(avecCadre && unePose)
    var noir by remember { mutableStateOf(false) }; var details by remember { mutableStateOf(false) }; var aide by remember { mutableStateOf(false) }

    DisposableEffect(Unit) { val f = (c as? ComponentActivity)?.window; f?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON); onDispose { f?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) } }
    LaunchedEffect(e.ref) {
        AppareilUsb.recevoir(c.applicationContext) { d ->
            val refus = if (!Compte.ouvert) "Ta durée est terminée : les nouvelles photos ne sont plus mises dans la galerie."
                else if (Compte.photosMax > 0 && e.photos.size >= Compte.photosMax) "Cet événement a atteint son maximum de ${Compte.photosMax} photos." else null
            if (refus != null) withContext(Dispatchers.Main) { message = refus }
            else try {
                val f = e.nouveauFichier("photo")
                if (cadre) Dessin.composer(listOf(d), e.style.copy(fondDerriere = "", beaute = 0, filtre = "original"), f) // jamais de retouche sur le travail du photographe
                else AppareilUsb.entiere(d, f)
                val petite = lireVignette(f, 900)
                withContext(Dispatchers.Main) { derniere = petite; recues++; message = null }
                Envois.relancer()
            } catch (x: CancellationException) { throw x } catch (x: Exception) { withContext(Dispatchers.Main) { message = "Une photo n'a pas pu être enregistrée : ${x.message}" } }
        }
    }
    Page("Mode photographe", nav) {
        when (AppareilUsb.etat) {
            EtatUsb.PRET -> Text("${AppareilUsb.nom} : prends tes photos, elles arrivent ici toutes seules.", color = Color(0xFF2E9E4F), fontWeight = FontWeight.Bold)
            EtatUsb.CONNEXION -> Text("${AppareilUsb.nom} : appareil trouvé, connexion…")
            EtatUsb.REFUSE -> { Text("Appareil trouvé. Android demande ton accord pour l'utiliser."); Grand("Autoriser l'appareil photo") { AppareilUsb.autoriser() } }
            EtatUsb.ERREUR -> { Erreur(AppareilUsb.erreur); Note("Je réessaie tout seul. Si ça dure : éteins l'appareil photo, rebranche le câble, rallume-le.") }
            EtatUsb.ABSENT -> {
                Text("Je cherche l'appareil photo…", fontWeight = FontWeight.Bold)
                Note("1. Règle la qualité des photos sur JPEG, ou RAW + JPEG.")
                Note("2. Branche le câble de l'appareil photo. S'il finit par une grosse prise USB, ajoute un adaptateur USB-C « OTG ».")
                Note("3. Allume l'appareil, puis touche « OK » quand Android demande l'autorisation.")
            }
        }
        if (AppareilUsb.brutes >= 2) Erreur("L'appareil n'envoie que du RAW. Dans son menu, mets la qualité sur JPEG, ou sur RAW + JPEG.")
        Erreur(message)
        Text("Photos reçues : $recues", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        if (Envois.attente > 0) Note("${Envois.attente} en attente d'envoi. ${Envois.erreur ?: ""}") else if (recues > 0) Text("Tout est en ligne", color = Color(0xFF2E9E4F))
        derniere?.let { Image(it.asImageBitmap(), "Dernière photo reçue", Modifier.fillMaxWidth().heightIn(max = 340.dp), contentScale = ContentScale.Fit) }
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { Code(e.lienGalerie, 220); Note("Les invités scannent ce QR code et retrouvent toutes les photos.") }
        if (unePose) Row(verticalAlignment = Alignment.CenterVertically) { Column(Modifier.weight(1f)) { Text("Mettre le cadre de l'événement"); Note("Sans le cadre, la photo part entière. Avec le cadre, elle est recadrée au format de l'événement.") }; Switch(avecCadre, { avecCadre = it }) }
        LigneLegende("Écran noir", Icons.Filled.DarkMode, "Pour ranger le téléphone dans une poche sans rien toucher. Les photos continuent d'arriver.") { noir = true }
        TextButton({ aide = !aide }) { Text("Réglages selon la marque") }
        if (aide) {
            Note("Canon : Aucun mode USB à choisir. Coupe le Wi-Fi de l'appareil : sur plusieurs modèles, il bloque le câble.")
            Note("Nikon : Aucun mode USB à choisir sur les modèles récents. S'il apparaît comme une clé USB, mets son option USB sur MTP/PTP.")
            Note("Sony : Dans le menu USB, choisis « PC à distance » (ou « Prise de vue à distance »). Enregistre sur l'appareil ET sur l'ordinateur, pour garder tes photos sur la carte.")
            Note("Fujifilm : Mode de connexion : « USB TETHER SHOOTING AUTO ». Fais une photo d'essai et vérifie qu'elle est aussi sur la carte : selon le réglage, elle peut ne pas y aller.")
            Note("Autre marque : Choisis le mode USB « PTP », « MTP » ou « ordinateur », jamais « stockage » ni « webcam ».")
            Note("L'appareil n'est pas trouvé : prends un câble qui transmet les données, pas un câble de charge. Sur Samsung, regarde si le « Blocage auto » empêche l'USB. Puis éteins et rallume l'appareil photo.")
        }
        TextButton({ details = !details }) { Text("Détails du branchement") }
        if (details) for (l in AppareilUsb.lignes.takeLast(20)) Note(l)
    }
    if (noir) {
        BackHandler { }
        Box(Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) { detectTapGestures(onLongPress = { noir = false }) }, Alignment.BottomCenter) { Text("Garde le doigt appuyé pour revenir", Modifier.padding(bottom = 60.dp), color = Color(0xFF555555)) }
    }
}
