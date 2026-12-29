@file:OptIn(ExperimentalLayoutApi::class)
package fr.fwi360.monphotobooth

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.*
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.*
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

val ORANGE = Color(0xFFD97706); val VERT = Color(0xFF1B8A4B)

fun ouvrirPage(c: Context, u: String) = try { c.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(u))) } catch (e: ActivityNotFoundException) { }

/** Ligne de menu avec une petite légende : chaque bouton dit ce qui va se passer. */
@Composable
fun LigneLegende(titre: String, icone: ImageVector, legende: String, clic: () -> Unit) = Card(Modifier.fillMaxWidth().clickable(onClick = clic)) {
    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icone, null, tint = MaterialTheme.colorScheme.primary); Spacer(Modifier.width(14.dp))
        Column { Text(titre, fontWeight = FontWeight.SemiBold); Note(legende) }
    }
}

fun texteReste(fin: Long, maintenant: Long = System.currentTimeMillis()): String {
    val m = (fin - maintenant + 59_999) / 60_000
    if (m <= 0) return "Ton accès est terminé"
    val j = m / 1440; val h = m % 1440 / 60; val n = m % 60
    return if (j > 0) "Il te reste $j jour${if (j > 1) "s" else ""}" + (if (h > 0) " et $h h" else "") else if (h > 0) "Il te reste $h h" + (if (n > 0) " %02d".format(n) else "") else "Il te reste $n min"
}

/** Temps d'accès restant : vert, orange dans les deux dernières heures, rouge quand c'est fini. */
@Composable
fun TempsRestant() {
    if (!Compte.inscrit || Compte.fin <= 0 || Compte.coupe) return
    var t by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { delay(30_000); t = System.currentTimeMillis() } }
    val reste = Compte.fin - t; val k = if (reste <= 0) MaterialTheme.colorScheme.error else if (reste < 7_200_000) ORANGE else VERT
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.Schedule, null, tint = k); Spacer(Modifier.width(10.dp))
        Column { Text(if (Compte.fin > SANS_FIN) "Accès ouvert" else texteReste(Compte.fin, t), color = k, fontWeight = FontWeight.Bold); if (reste > 0 && Compte.fin <= SANS_FIN) Note("Jusqu'au ${jour(Compte.fin)}") }
    }
}

/** La règle des 2 appareils, dite partout où l'on se connecte. */
@Composable
fun AvisAppareils() = Row(verticalAlignment = Alignment.CenterVertically) {
    Icon(Icons.Filled.Lock, null, tint = ORANGE); Spacer(Modifier.width(10.dp))
    Text("${Compte.maxAppareils} appareils au maximum. Avec un appareil de plus, tous sont bloqués, pas seulement le dernier.", color = ORANGE, style = MaterialTheme.typography.bodySmall)
}

private val INDICES = mapOf(DecodeHintType.TRY_HARDER to true)
private fun lire(s: LuminanceSource): String? = try { QRCodeReader().decode(BinaryBitmap(HybridBinarizer(s)), INDICES).text } catch (e: ReaderException) { null }
/** QR code trouvé dans une image du téléphone. */
fun lireQr(b: Bitmap): String? { val p = IntArray(b.width * b.height); b.getPixels(p, 0, b.width, 0, 0, b.width, b.height); return lire(RGBLuminanceSource(b.width, b.height, p)) }

@Composable
fun LecteurQr(lu: (String) -> Unit) {
    val c = LocalContext.current; val vie = LocalLifecycleOwner.current; val portee = rememberCoroutineScope()
    var camera by remember { mutableStateOf(false) }; var erreur by remember { mutableStateOf<String?>(null) }
    fun recevoir(t: String?) { val k = t?.let(Compte::codeQr); if (k != null) { erreur = null; camera = false; lu(k) } else erreur = "Ce n'est pas un QR code de connexion Mon Photobooth Perso." }
    val demande = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { if (it) camera = true else erreur = "Autorise l'appareil photo dans les réglages du téléphone." }
    val choix = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { u -> if (u != null) portee.launch {
        val t = withContext(Dispatchers.IO) { try { c.contentResolver.openInputStream(u)?.use { it.readBytes() }?.let { Dessin.lire(it, 1600) }?.let(::lireQr) } catch (e: java.io.IOException) { null } }
        if (t == null) erreur = "Aucun QR code trouvé dans cette image." else recevoir(t)
    } }
    if (camera) {
        val vue = remember { PreviewView(c).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE } }
        DisposableEffect(Unit) {
            val file = java.util.concurrent.Executors.newSingleThreadExecutor(); val f = ProcessCameraProvider.getInstance(c); var fini = false
            val analyse = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            analyse.setAnalyzer(file) { i ->
                val t = i.use { val p = it.planes[0]; val o = ByteArray(p.rowStride * it.height); p.buffer.get(o, 0, minOf(o.size, p.buffer.remaining())); lire(PlanarYUVLuminanceSource(o, p.rowStride, it.height, 0, 0, it.width, it.height, false)) }
                if (t != null) vue.post { if (camera) recevoir(t) }
            }
            f.addListener({ if (!fini) try { f.get().unbindAll(); f.get().bindToLifecycle(vie, CameraSelector.DEFAULT_BACK_CAMERA, Preview.Builder().build().also { it.surfaceProvider = vue.surfaceProvider }, analyse) } catch (e: Exception) { camera = false; erreur = "L'appareil photo ne répond pas : choisis plutôt l'image du QR code." } }, ContextCompat.getMainExecutor(c))
            onDispose { fini = true; analyse.clearAnalyzer(); file.shutdown(); try { f.get().unbindAll() } catch (e: Exception) { } }
        }
        AndroidView({ vue }, Modifier.fillMaxWidth().height(280.dp).clip(RoundedCornerShape(14.dp)))
    }
    LigneLegende(if (camera) "Arrêter la lecture" else "Lire avec l'appareil photo", Icons.Filled.QrCodeScanner, "Si le QR code est sur un autre écran ou sur papier.") {
        erreur = null; if (camera) camera = false else if (ContextCompat.checkSelfPermission(c, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) camera = true else demande.launch(Manifest.permission.CAMERA)
    }
    LigneLegende("Choisir l'image du QR code", Icons.Filled.Image, "Si tu l'as reçu sur ce téléphone, par WhatsApp ou par mail.") { erreur = null; choix.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
    Erreur(erreur)
}

/** En-tête aux couleurs de l'application, avec le logo 360 FWI. */
@Composable
fun EnTeteLogo() = Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Brush.linearGradient(listOf(Color(0xFFFF785A), Color(0xFFDE3094))))) {
    Box(Modifier.matchParentSize()) { Image(painterResource(R.drawable.logo360), null, Modifier.align(Alignment.CenterEnd).requiredSize(210.dp).offset(60.dp, 14.dp).rotate(-14f), colorFilter = ColorFilter.tint(Color.White), alpha = 0.13f) }
    Row(Modifier.padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
        Image(painterResource(R.drawable.logo360), "Logo 360 FWI", Modifier.size(88.dp).background(Color.White, CircleShape).padding(5.dp)); Spacer(Modifier.width(16.dp))
        Column { Text("Mon Photobooth Perso", color = Color.White, fontSize = 22.sp, lineHeight = 26.sp, fontWeight = FontWeight.Black); Text("by 360 FWI", color = Color.White, fontWeight = FontWeight.SemiBold) }
    }
}

@Composable
fun BoutonAvis() {
    val c = LocalContext.current; val l = Compte.reglages.optString("avis_android")
    if (l.startsWith("https://")) LigneLegende("Noter l'application", Icons.Filled.Star, "Ton avis sur Google Play nous aide beaucoup.") { ouvrirPage(c, l) }
}

@Composable
fun ContactVue(nav: Navigation) {
    val c = LocalContext.current; val portee = rememberCoroutineScope()
    var texte by remember { mutableStateOf("") }; var envoi by remember { mutableStateOf(false) }; var envoye by remember { mutableStateOf(false) }; var erreur by remember { mutableStateOf<String?>(null) }
    Page("Contact et assistance", nav) {
        if (Compte.inscrit && !Compte.deconnecte) {
            Titre("Écrire un message"); Champ(texte, "Que s'est-il passé ?", lignes = 8) { texte = it; envoye = false }
            Grand(if (envoi) "Envoi…" else "Envoyer à 360 FWI", !envoi && texte.trim().length >= 3) { envoi = true; portee.launch { erreur = Compte.ecrire(texte.trim()); envoi = false; if (erreur == null) { envoye = true; texte = "" } } }
            if (envoye) Text("Message envoyé. 360 FWI te répond par mail ou par téléphone.", color = VERT)
            Erreur(erreur); Note("Ta référence, le modèle de ton appareil et la version de l'application partent avec, pour t'aider plus vite.")
        }
        Titre("Nous joindre")
        LigneLegende("WhatsApp", Icons.Filled.Chat, "Écris-nous sur WhatsApp.") { ouvrirPage(c, "https://wa.me/596696968984") }
        LigneLegende("Appeler", Icons.Filled.Phone, "+596 696 96 89 84") { ouvrirPage(c, "tel:+596696968984") }
        LigneLegende("Mail", Icons.Filled.Email, "360fwi972@gmail.com") { ouvrirPage(c, "mailto:360fwi972@gmail.com?subject=Mon%20Photobooth%20Perso") }
        LigneLegende("Site Internet", Icons.Filled.Language, "360fwi972.com") { ouvrirPage(c, "https://360fwi972.com/") }
    }
}

/** Ce que le lien du diaporama fait, étape par étape, avant de l'envoyer. */
@Composable
fun TeleVue(nav: Navigation, e: Evenement) {
    val c = LocalContext.current; val lien = "${BuildConfig.SERVEUR}/d/${e.ref}"
    Page("Diaporama sur une télé", nav) {
        Text("Les photos de l'événement défilent en grand sur une télé ou un ordinateur. Rien n'est envoyé à part un lien.", style = MaterialTheme.typography.titleMedium)
        listOf("Envoie-toi le lien, ou recopie-le dans l'ordinateur.", "Ouvre-le sur l'ordinateur branché à la télé, ou dans le navigateur de la télé.", "Touche « Plein écran ». Les photos changent toutes les 6 secondes et les nouvelles arrivent toutes seules.").forEachIndexed { i, t ->
            Row { Box(Modifier.size(28.dp).background(MaterialTheme.colorScheme.primary, CircleShape), Alignment.Center) { Text("${i + 1}", color = MaterialTheme.colorScheme.onPrimary, fontWeight = FontWeight.Bold) }; Spacer(Modifier.width(12.dp)); Text(t) }
        }
        Note("Il faut Internet sur la télé ou l'ordinateur. Les vidéos ne passent pas, seulement les photos et les GIF.")
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { Code(lien, 200); Text(lien, textAlign = TextAlign.Center) }
        Grand("Envoyer le lien") { partagerTexte(c, "Diaporama « ${e.nom} » : ouvre ce lien sur l'ordinateur ou la télé, puis touche « Plein écran ».\n$lien") }
    }
}

/** Résultat d'une démo : la photo couverte de logos, son QR code valable 24 h, et le chemin vers la vraie version. */
@Composable
fun DemoResultat(nav: Navigation, f: File, refaire: () -> Unit) {
    var lien by remember { mutableStateOf<String?>(null) }; var cherche by remember { mutableStateOf(true) }
    LaunchedEffect(f) { Compte.demoFaite(); lien = withContext(Dispatchers.IO) { Demo.image(f) }?.let { Compte.lienDemo(it) }; cherche = false }
    DisposableEffect(f) { onDispose { Demo.effacer(f) } }
    Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text("C'était une démo", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Souvenir(f, Modifier.fillMaxWidth().height(360.dp))
        Text("La vraie photo est nette, sans logo, gardée dans la galerie de ton événement et prête à imprimer.", textAlign = TextAlign.Center)
        lien?.let { Code(it, 150); Note("Scanne ce QR code comme un invité : la photo de démo reste en ligne 24 heures.") } ?: if (cherche) Note("Je prépare ton QR code de démo…") else Unit
        Grand("Choisir une durée") { nav.remplacer(Ecran.Acces) }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) { OutlinedButton(refaire, enabled = Compte.demos < Demo.MAX) { Text("Refaire une démo") }; OutlinedButton({ nav.retour() }) { Text("Terminer") } }
    }
}
