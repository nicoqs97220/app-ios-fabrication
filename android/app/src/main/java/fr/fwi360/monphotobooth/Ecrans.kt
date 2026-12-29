@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
package fr.fwi360.monphotobooth

import android.app.DatePickerDialog
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.print.PrintHelper
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

const val SANS_FIN = 4_099_000_000_000L
fun jour(t: Long): String = SimpleDateFormat("d MMMM yyyy 'à' HH:mm", Locale.FRANCE).format(Date(t))
fun dateLisible(d: String): String = try { SimpleDateFormat("d MMMM yyyy", Locale.FRANCE).format(SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(d)!!) } catch (e: Exception) { "sans date" }

fun qr(texte: String, cote: Int = 700): Bitmap {
    val m = QRCodeWriter().encode(texte, BarcodeFormat.QR_CODE, cote, cote, mapOf(EncodeHintType.MARGIN to 2)); val p = IntArray(cote * cote)
    for (y in 0 until cote) for (x in 0 until cote) p[y * cote + x] = if (m[x, y]) 0xFF000000.toInt() else 0xFFFFFFFF.toInt()
    return Bitmap.createBitmap(p, cote, cote, Bitmap.Config.ARGB_8888)
}

fun partagerTexte(c: Context, t: String) = c.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, t), "Envoyer"))
fun partagerFichier(c: Context, f: File, type: String) {
    val u = FileProvider.getUriForFile(c, c.packageName + ".fichiers", f)
    c.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType(type).putExtra(Intent.EXTRA_STREAM, u).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), "Envoyer"))
}
fun imprimer(c: Context, f: File) { PrintHelper(c).apply { scaleMode = PrintHelper.SCALE_MODE_FIT; colorMode = PrintHelper.COLOR_MODE_COLOR }.printBitmap(f.name, Dessin.lire(f.readBytes()) ?: return) }

@Composable
fun Page(titre: String, nav: Navigation, actions: @Composable RowScope.() -> Unit = {}, contenu: @Composable ColumnScope.() -> Unit) {
    Scaffold(topBar = { TopAppBar(title = { Text(titre, maxLines = 1) }, actions = actions,
        navigationIcon = { if (!nav.racine) IconButton({ nav.retour() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Retour") } }) }) { m ->
        Box(Modifier.fillMaxSize().clipToBounds()) { Image(painterResource(R.drawable.logo360), null, Modifier.align(Alignment.BottomEnd).size(400.dp).offset(110.dp, 40.dp).rotate(-14f), colorFilter = ColorFilter.tint(MaterialTheme.colorScheme.onBackground), alpha = 0.05f) }
        Column(Modifier.padding(m).consumeWindowInsets(m).imePadding().verticalScroll(rememberScrollState()).padding(16.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp), content = contenu)
    }
}

@Composable fun Titre(t: String) = Text(t, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp))
@Composable fun Note(t: String) = Text(t, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
@Composable fun Erreur(t: String?) { if (t != null) Text(t, color = MaterialTheme.colorScheme.error) }
@Composable fun Champ(v: String, nom: String, clavier: KeyboardType = KeyboardType.Text, lignes: Int = 1, change: (String) -> Unit) =
    OutlinedTextField(v, change, label = { Text(nom) }, singleLine = lignes == 1, maxLines = lignes, keyboardOptions = KeyboardOptions(keyboardType = clavier), modifier = Modifier.fillMaxWidth().testTag(nom))
@Composable fun Grand(t: String, actif: Boolean = true, clic: () -> Unit) = Button(clic, enabled = actif, modifier = Modifier.fillMaxWidth().heightIn(min = 54.dp)) { Text(t, style = MaterialTheme.typography.titleMedium) }

@Composable
fun Choix(liste: List<Pair<String, String>>, choisi: String, change: (String) -> Unit) = FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    for ((k, t) in liste) FilterChip(k == choisi, { change(k) }, { Text(t) })
}

@Composable
fun Confirmer(titre: String, texte: String, oui: String, fermer: () -> Unit, action: () -> Unit) = AlertDialog(fermer, title = { Text(titre) }, text = { Text(texte) },
    confirmButton = { TextButton({ fermer(); action() }) { Text(oui, color = MaterialTheme.colorScheme.error) } }, dismissButton = { TextButton(fermer) { Text("Annuler") } })

@Composable
fun AccueilVue(nav: Navigation) {
    fun avecCompte(e: Ecran) = if (Compte.inscrit && !Compte.deconnecte) nav.aller(e) else nav.aller(Ecran.Inscription(e))
    Page("Mon Photobooth Perso", nav, actions = { IconButton({ avecCompte(Ecran.MonCompte) }) { Icon(Icons.Filled.AccountCircle, "Mon compte") } }) {
        EnTeteLogo()
        if (Compte.message.isNotEmpty()) Card { Text(Compte.message, Modifier.padding(14.dp)) }
        Card(Modifier.fillMaxWidth().clickable { avecCompte(Ecran.Acces) }) {
            Column(Modifier.padding(16.dp)) { Text(when {
                Compte.coupe -> Compte.texteArret
                Compte.ouvert -> "Mon accès"
                else -> "Mon accès : voir les durées" }, fontWeight = FontWeight.Bold)
                TempsRestant()
                Note("Prépare ton événement gratuitement. La durée sert seulement à faire les photos.") }
        }
        Grand(if (Stock.evenements.isEmpty()) "Préparer mon premier événement" else "Nouvel événement") { avecCompte(Ecran.Formulaire(null)) }
        for (e in Stock.evenements) Card(Modifier.fillMaxWidth().clickable { nav.aller(Ecran.Fiche(e.ref)) }) {
            Column(Modifier.padding(16.dp)) { Text(e.nom, style = MaterialTheme.typography.titleMedium); Note("${dateLisible(e.date)} · ${e.photos.size} photo${if (e.photos.size > 1) "s" else ""}") }
        }
        if (Envois.attente > 0) Note("${Envois.attente} photo(s) en cours d'envoi. ${Envois.erreur ?: ""}")
        LigneLegende("Contact et assistance", Icons.Filled.SupportAgent, "Une question, un souci ? Écris à 360 FWI.") { nav.aller(Ecran.Contact) }
        BoutonAvis()
    }
}

@Composable
fun InscriptionVue(nav: Navigation, suite: Ecran?) {
    var qr by remember { mutableStateOf(Compte.qrRecu) }; var mode by remember { mutableStateOf(if (qr != null) "q" else "n") }; val deja = mode != "n"; LaunchedEffect(Compte.qrRecu) { Compte.qrRecu?.let { qr = it; mode = "q"; Compte.qrRecu = null } }
    var nom by remember { mutableStateOf("") }; var mail by remember { mutableStateOf("") }; var tel by remember { mutableStateOf("") }
    var id by remember { mutableStateOf("") }; var code by remember { mutableStateOf("") }; var erreur by remember { mutableStateOf<String?>(null) }; var envoi by remember { mutableStateOf(false) }; var pret by remember { mutableStateOf(false) }
    val portee = rememberCoroutineScope()
    fun suivre() { if (suite == null) nav.retour() else nav.remplacer(suite) }
    fun valider(continuer: Boolean) {
        envoi = true
        portee.launch {
            erreur = when (mode) { "q" -> Compte.connecterQr(qr ?: "", continuer); "d" -> Compte.connecter(id.trim(), code.trim(), continuer); else -> Compte.inscrire(nom.trim(), mail.trim(), tel.trim(), "") }
            envoi = false
            if (Compte.avertissement != null) erreur = null else if (erreur == null) { if (deja) suivre() else pret = true }
        }
    }
    Page(if (pret) "Ton compte est prêt" else "Mon compte", nav) {
        if (pret) {
            Identite(); Note("Note-les ou fais une capture d'écran : ils servent à ouvrir ton photobooth sur un autre appareil, Android ou iPhone. Tu les retrouves dans « Mon compte ».")
            AvisAppareils()
            Grand("Continuer") { suivre() }; return@Page
        }
        Choix(listOf("n" to "Nouveau", "d" to "J'ai un compte", "q" to "QR code"), mode) { mode = it; erreur = null }
        if (deja) AvisAppareils()
        if (mode == "q") {
            Note("Le QR code donné par 360 FWI, ou celui de « Mon compte » sur ton autre appareil.")
            LecteurQr { qr = it }; if (qr != null) Text("QR code lu", color = VERT, fontWeight = FontWeight.Bold)
        } else if (deja) { Champ(id, "Identifiant") { id = it }; Champ(code, "Mot de passe", KeyboardType.Password) { code = it } }
        else { Champ(nom, "Ton nom") { nom = it }; Champ(mail, "Adresse mail", KeyboardType.Email) { mail = it }; Champ(tel, "Téléphone (facultatif)", KeyboardType.Phone) { tel = it }
            Note("Ces informations vont à 360 FWI, seulement pour gérer ton accès et t'aider. Tu peux supprimer ton compte à tout moment dans « Mon compte ».") }
        Erreur(erreur)
        Grand(if (envoi) "Un instant…" else if (deja) "Me connecter" else "Créer mon compte", !envoi && (mode != "q" || qr != null)) { valider(false) }
    }
    Compte.avertissement?.let { Confirmer("Déjà ${Compte.maxAppareils} appareils", it, "Continuer et tout bloquer", { Compte.avertissement = null }) { valider(true) } }
}

@Composable
private fun Identite() = Card(Modifier.fillMaxWidth()) {
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("Référence : ${Compte.reference}", fontWeight = FontWeight.Bold); Text("Identifiant : ${Compte.pseudo ?: ""}"); Text("Mot de passe : ${Compte.code ?: ""}")
    }
}

@Composable
fun CompteVue(nav: Navigation) {
    var id by remember { mutableStateOf("") }; var code by remember { mutableStateOf("") }; var erreur by remember { mutableStateOf<String?>(null) }; var fait by remember { mutableStateOf(false) }; var suppression by remember { mutableStateOf(false) }
    val portee = rememberCoroutineScope()
    Page("Mon compte", nav) {
        Identite()
        Titre("Choisir mon identifiant et mon mot de passe")
        Champ(id, "Nouvel identifiant") { id = it }; Champ(code, "Nouveau mot de passe") { code = it }
        Note("Laisse vide ce que tu ne veux pas changer. 360 FWI les voit aussi, pour pouvoir t'aider : n'utilise pas un mot de passe qui te sert ailleurs.")
        Erreur(erreur); if (fait) Text("Enregistré")
        Grand("Enregistrer", id.isNotBlank() || code.isNotBlank()) { portee.launch { erreur = Compte.modifier(id, code); fait = erreur == null; if (fait) { id = ""; code = "" } } }
        Titre("Mon QR code · ${Compte.appareils.size} appareil${if (Compte.appareils.size > 1) "s" else ""} sur ${Compte.maxAppareils}")
        if (Compte.qr.isNotEmpty()) Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { Code(Compte.qr, 210) } else Note(if (Compte.verrou) Compte.texteArret else "Il s'affiche ici dès que tu as Internet.")
        for ((m, vu) in Compte.appareils) Text("$m · vu le ${jour(vu)}")
        AvisAppareils()
        Note("Scanne-le avec ton 2e appareil, dans « Mon compte », « QR code ». Ne le donne à personne. Tu changes de téléphone ? Demande un nouveau QR code à 360 FWI.")
        LigneLegende("Contact et assistance", Icons.Filled.SupportAgent, "Écris-nous si quelque chose ne va pas.") { nav.aller(Ecran.Contact) }
        BoutonAvis()
        TextButton({ suppression = true }) { Text("Supprimer mon compte", color = MaterialTheme.colorScheme.error) }
    }
    if (suppression) Confirmer("Supprimer ton compte ?", "Tes coordonnées et ton accès sont effacés, même s'il te reste du temps. Les photos restent sur cet appareil.", "Oui, supprimer", { suppression = false }) {
        portee.launch { erreur = Compte.supprimer(); if (erreur == null) nav.accueil() }
    }
}

@Composable
fun AccesVue(nav: Navigation) {
    var tarifs by remember { mutableStateOf<List<Pair<String, Double?>>>(emptyList()) }
    LaunchedEffect(Unit) { tarifs = Reseau.tarifs(); Compte.synchroniser() }
    Page("Mon accès", nav) {
        Text(when { Compte.coupe -> Compte.texteArret; Compte.ouvert -> "Ton accès est ouvert."; else -> "Pas de durée en cours." }, style = MaterialTheme.typography.titleMedium)
        TempsRestant()
        Titre("Les durées")
        for ((t, p) in tarifs) Card(Modifier.fillMaxWidth()) { Row(Modifier.padding(16.dp)) { Text(t, Modifier.weight(1f), fontWeight = FontWeight.Bold); Text(p?.let { String.format(Locale.FRANCE, "%.2f €", it) } ?: "") } }
        Note("Pour ouvrir une durée sur Android, contacte 360 FWI en donnant ta référence ${Compte.reference}. Elle s'ouvre sur tous tes appareils.")
    }
}

/** Image choisie dans le téléphone, réduite pour l'événement. */
@Composable
private fun choisirImage(cote: Int, fait: (ByteArray) -> Unit): () -> Unit {
    val c = LocalContext.current; val portee = rememberCoroutineScope()
    val l = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { u: Uri? ->
        if (u != null) portee.launch {
            withContext(Dispatchers.IO) {
                c.contentResolver.openInputStream(u)?.use { it.readBytes() }?.let { Dessin.lire(it, cote) }?.let { b ->
                    val e = minOf(1f, cote.toFloat() / maxOf(b.width, b.height)); val p = if (e < 1f) Bitmap.createScaledBitmap(b, (b.width * e).toInt(), (b.height * e).toInt(), true) else b
                    ByteArrayOutputStream().also { o -> p.compress(Bitmap.CompressFormat.JPEG, 88, o) }.toByteArray()
                }
            }?.let(fait)
        }
    }
    return { l.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
}

private val COULEURS = listOf("#FFFFFF", "#141414", "#F4E3D7", "#F08CA6", "#B3224A", "#A3182B", "#F2A541", "#C9A24B", "#0F6B5C", "#A9CBE8", "#234A6B", "#7A4E8A")

@Composable
private fun Couleurs(choisie: String, change: (String) -> Unit) = FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
    for (k in COULEURS) Box(Modifier.size(40.dp).background(Color(Dessin.couleur(k)), RoundedCornerShape(8.dp)).border(if (k.equals(choisie, true)) 4.dp else 1.dp, if (k.equals(choisie, true)) MaterialTheme.colorScheme.primary else Color.Gray, RoundedCornerShape(8.dp)).clickable { change(k) })
}

@Composable
fun Apercu(st: Style, hauteur: Int = 380) {
    val b by produceState<Bitmap?>(null, st) { value = withContext(Dispatchers.Default) { try { Dessin.feuille(st, 0.4f) { i, z -> Dessin.filtrer(Dessin.exemple(i, z, st), st.filtre) } } catch (e: Exception) { null } } }
    Box(Modifier.fillMaxWidth().height(hauteur.dp), Alignment.Center) { b?.let { Image(it.asImageBitmap(), "Aperçu de la photo", Modifier.fillMaxHeight().border(1.dp, Color.Gray), contentScale = ContentScale.Fit) } }
}

@Composable
fun FormulaireVue(nav: Navigation, e: Evenement?) {
    val c = LocalContext.current
    val j = remember { JSONObject((e?.j ?: Stock.vierge()).toString()) }; val depart = remember { Evenement(e?.dossier ?: File(c.cacheDir, "vide"), j) }
    var nom by remember { mutableStateOf(j.optString("nom")) }; var date by remember { mutableStateOf(j.optString("date")) }; var st by remember { mutableStateOf(depart.style) }
    var forfait by remember { mutableStateOf(depart.forfait.takeIf { it > 0 }?.toString() ?: "") }; val questions = remember { mutableStateListOf<Question>().apply { addAll(depart.questions) } }
    var decompte by remember { mutableStateOf(depart.decompte) }; var annonce by remember { mutableStateOf(depart.annonce) }
    var types by remember { mutableStateOf(depart.types.ifEmpty { listOf("photo") }) }
    var fondPhoto by remember { mutableStateOf<ByteArray?>(null) }; var derriere by remember { mutableStateOf<ByteArray?>(null) }; var erreur by remember { mutableStateOf<String?>(null) }
    fun temp(n: String, d: ByteArray) = File(c.cacheDir, "$n-${System.nanoTime()}.jpg").apply { writeBytes(d) }
    val prendreFond = choisirImage(2000) { fondPhoto = it; st = st.copy(fondPhoto = temp("fond", it), decor = st.decor.copy(fond = "image", marge = true)) }
    val prendreDerriere = choisirImage(2000) { derriere = it; st = st.copy(imageDerriere = temp("derriere", it), fondDerriere = "image") }
    Page(if (e == null) "Nouvel événement" else "Modifier", nav) {
        Champ(nom, "Nom de l'événement") { nom = it }
        OutlinedButton({
            val k = Calendar.getInstance(); try { k.time = SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(date)!! } catch (x: Exception) { }
            DatePickerDialog(c, { _, a, m, d -> date = String.format(Locale.US, "%04d-%02d-%02d", a, m + 1, d) }, k.get(Calendar.YEAR), k.get(Calendar.MONTH), k.get(Calendar.DAY_OF_MONTH)).show()
        }, Modifier.fillMaxWidth()) { Text("Date : ${dateLisible(date)}") }
        Titre("Ce que les invités peuvent faire"); FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((k, t) in Evenement.TYPES) if (Compte.permis(k)) FilterChip(k in types, { types = if (k in types) (types - k).ifEmpty { types } else types + k }, { Text(t) })
        }
        Titre("Temps avant la prise"); Choix(listOf(3, 5, 10, 15).map { "$it" to "$it s" }, "$decompte") { decompte = it.toInt() }
        Row(verticalAlignment = Alignment.CenterVertically) { Switch(annonce, { annonce = it }); Spacer(Modifier.width(10.dp)); Column { Text("Afficher « Préparez-vous ! »"); Note("3 secondes avant le décompte, pour que les autres s'écartent.") } }
        Apercu(st)
        Titre("Format de la photo"); Choix(Format.entries.map { it.cle to it.court }, st.format.cle) { st = st.copy(format = Format.de(it), decor = st.decor.copy(photoPos = emptyList())) }; Note(st.format.titre)
        Titre("Cadre"); FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (st.format.poses == 1) FilterChip(!st.decor.marge, { st = st.copy(decor = st.decor.copy(marge = false)) }, { Text("Sans cadre") })
            for ((n, d) in Decor.modeles) FilterChip(st.decor.fond == d.fond && st.decor.couleur1 == d.couleur1 && st.decor.couleur2 == d.couleur2 && st.decor.marge, { st = st.copy(decor = d.copy(texte = st.decor.texte, sousTexte = st.decor.sousTexte)) }, { Text(n) })
            FilterChip(st.decor.fond == "image", prendreFond, { Text("Mon image de fond") })
        }
        Champ(st.decor.texte, "Texte sur la photo") { st = st.copy(decor = st.decor.copy(texte = it)) }
        Champ(st.decor.sousTexte, "Deuxième ligne") { st = st.copy(decor = st.decor.copy(sousTexte = it)) }
        Choix(listOf("elegante" to "Élégante", "moderne" to "Moderne", "manuscrite" to "Manuscrite"), st.decor.police) { st = st.copy(decor = st.decor.copy(police = it)) }
        Text("Couleur du texte"); Couleurs(st.decor.couleurTexte) { st = st.copy(decor = st.decor.copy(couleurTexte = it)) }
        Text("Forme des photos"); Choix(listOf("rectangle" to "Rectangle", "arrondi" to "Coins ronds", "ovale" to "Ovale"), st.decor.forme) { st = st.copy(decor = st.decor.copy(forme = it)) }
        if (Compte.permis("filtres")) { Titre("Filtre de couleur"); Choix(Dessin.filtres, st.filtre) { st = st.copy(filtre = it) } }
        Titre("Derrière les invités"); Choix(Retouche.fonds, st.fondDerriere) { if (it == "image" && st.imageDerriere == null) prendreDerriere() else st = st.copy(fondDerriere = it) }
        if (st.fondDerriere == "couleur") Couleurs(st.couleurDerriere) { st = st.copy(couleurDerriere = it) }
        if (st.fondDerriere == "image") OutlinedButton(prendreDerriere) { Text("Changer l'image") }
        Titre("Filtre beauté"); Choix(Retouche.niveaux.mapIndexed { i, t -> "$i" to t }, "${st.beaute}") { st = st.copy(beaute = it.toInt()) }
        Note("Le fond et la peau sont retouchés sur la photo finie, sur cet appareil.")
        Titre("Nombre de photos prévues"); Champ(forfait, "Facultatif", KeyboardType.Number) { forfait = it.filter(Char::isDigit).take(5) }
        Titre("Questionnaire pour les invités")
        questions.forEachIndexed { i, q ->
            Card(Modifier.fillMaxWidth()) { Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) { Box(Modifier.weight(1f)) { Champ(q.texte, "Question ${i + 1}", lignes = 3) { questions[i] = q.copy(texte = it) } }; IconButton({ questions.removeAt(i) }) { Icon(Icons.Filled.Delete, "Supprimer la question") } }
                Choix(Question.genres, q.genre) { questions[i] = q.copy(genre = it) }
                if (q.genre == "choix") { var t by remember(q.id) { mutableStateOf(q.choix.joinToString(", ")) }; Champ(t, "Réponses séparées par des virgules") { t = it; questions[i] = q.copy(choix = it.split(",").map(String::trim).filter(String::isNotEmpty)) } }
                Row(verticalAlignment = Alignment.CenterVertically) { Switch(q.obligatoire, { questions[i] = q.copy(obligatoire = it) }); Spacer(Modifier.width(10.dp)); Text("Réponse obligatoire") }
            } }
        }
        if (questions.size < 8) OutlinedButton({ questions.add(Question()) }) { Text("Ajouter une question") }
        Note("Les questions s'affichent après la photo, avant le QR code. Les réponses restent sur cet appareil.")
        Erreur(erreur)
        Grand("Enregistrer") {
            if (nom.isBlank()) { erreur = "Écris le nom de l'événement."; return@Grand }
            try {
                j.put("nom", nom.trim()).put("date", date).put("format_photo", st.format.cle).put("decor_photo", st.decor.json()).put("filtre_photo", st.filtre).put("types", JSONArray((if (j.optJSONArray("types")?.toString()?.contains("video360") == true) listOf("video360") else emptyList()) + Evenement.TYPES.keys.filter { it in types }))
                j.put("capture", (j.optJSONObject("capture") ?: JSONObject()).put("compte_a_rebours_s", decompte).put("annonce", annonce))
                for (k in listOf("fond_derriere", "fond_derriere_couleur", "beaute", "forfait_photos", "questions")) j.remove(k)
                if (st.fondDerriere.isNotEmpty()) j.put("fond_derriere", st.fondDerriere)
                if (st.fondDerriere == "couleur") j.put("fond_derriere_couleur", st.couleurDerriere)
                if (st.beaute > 0) j.put("beaute", st.beaute)
                forfait.toIntOrNull()?.takeIf { it > 0 }?.let { j.put("forfait_photos", it) }
                questions.filter { it.valable }.takeIf { it.isNotEmpty() }?.let { l -> j.put("questions", JSONArray(l.map(Question::json))) }
                val n = Stock.enregistrer(j, e, fondPhoto, derriere)
                if (e == null) nav.remplacer(Ecran.Fiche(n.ref)) else nav.retour()
            } catch (x: Exception) { erreur = x.message ?: "Enregistrement impossible." }
        }
    }
}

@Composable
fun FicheVue(nav: Navigation, e: Evenement) {
    val c = LocalContext.current; var suppression by remember { mutableStateOf(false) }; var code by remember { mutableStateOf(false) }
    val photos = remember(e, Envois.tour) { e.photos }; val fichiers = remember(e, Envois.tour) { e.fichiers }; val reste = e.forfait - photos.size; val reponses = remember(e) { Stock.reponses(e).length() }
    val plein = (e.forfait > 0 && reste <= 0) || (Compte.photosMax > 0 && photos.size >= Compte.photosMax)
    Page(e.nom, nav, actions = { IconButton({ nav.aller(Ecran.Formulaire(e.ref)) }) { Icon(Icons.Filled.Edit, "Modifier") } }) {
        Note("${dateLisible(e.date)} · ${e.ref}")
        if (e.forfait > 0) Text(if (reste > 0) "Il reste $reste photo${if (reste > 1) "s" else ""} sur ${e.forfait}" else "Forfait de ${e.forfait} photos terminé", fontWeight = FontWeight.Bold)
        Grand("Lancer le photobooth", e.types.any { it != "photo" || !plein }) { nav.aller(if (Compte.ouvert) Ecran.Seance(e.ref) else Ecran.Acces) }
        TempsRestant()
        // Demande de NicosS (29/12/2026) : un photographe garde son appareil, ses photos arrivent ici par le câble.
        if (Compte.permis("photo")) LigneLegende("Mode photographe", Icons.Filled.CameraEnhance, "Branche ton appareil photo avec un câble. Chaque photo que tu prends arrive ici et part dans la galerie des invités.") { nav.aller(if (Compte.ouvert) Ecran.Photographe(e.ref) else Ecran.Acces) }
        if (!Compte.ouvert) { Note("Les photos demandent une durée en cours."); LigneLegende("Essayer en démo, gratuitement", Icons.Filled.AutoAwesome, "Tout marche pour de vrai, mais la photo est petite et couverte de logos. Elle n'est pas gardée.") { nav.aller(if (Compte.demoPossible) Ecran.Seance(e.ref, true) else Ecran.Acces) } }
        Titre("Galerie de l'événement")
        LigneLegende("Voir toutes les photos", Icons.Filled.PhotoLibrary, "Ouvre la page Internet avec tout ce qui a été pris pendant l'événement.") { ouvrirPage(c, e.lienGalerie) }
        LigneLegende("QR code de la galerie", Icons.Filled.QrCode2, "À montrer ou à imprimer : les invités le scannent et retrouvent toutes les photos.") { code = true }
        LigneLegende("Envoyer le lien aux invités", Icons.Filled.Share, "Par WhatsApp, SMS ou mail.") { partagerTexte(c, "Toutes les photos : ${e.lienGalerie}") }
        LigneLegende("Diaporama sur une télé ou un ordinateur", Icons.Filled.Tv, "Donne un lien à ouvrir sur le grand écran : les photos y défilent toutes seules.") { nav.aller(Ecran.Tele(e.ref)) }
        if (reponses > 0) LigneLegende("Réponses au questionnaire ($reponses)", Icons.Filled.Checklist, "Ce que les invités ont répondu ; tu peux l'envoyer en tableau.") { partagerFichier(c, Stock.csv(e), "text/csv") }
        LigneLegende("Modifier l'événement", Icons.Filled.Edit, "Nom, date, cadre, format des photos, temps avant la prise.") { nav.aller(Ecran.Formulaire(e.ref)) }
        if (Envois.attente > 0) Note("${Envois.attente} photo(s) en cours d'envoi. ${Envois.erreur ?: ""}")
        Titre("${fichiers.size} souvenir${if (fichiers.size > 1) "s" else ""}")
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { for (f in fichiers.take(200)) key(f.name) { Vignette(f, 104) { nav.aller(Ecran.Photo(e.ref, f.name)) } } }
        if (fichiers.isEmpty()) Apercu(e.style, 300)
        TextButton({ suppression = true }) { Text("Supprimer l'événement de cet appareil", color = MaterialTheme.colorScheme.error) }
    }
    if (code) AlertDialog({ code = false }, confirmButton = { TextButton({ code = false }) { Text("Fermer") } }, title = { Text("Toutes les photos") }, text = { Code(e.lienGalerie, 260) })
    if (suppression) Confirmer("Supprimer « ${e.nom} » ?", "Les photos et les réponses gardées sur cet appareil sont effacées. Celles déjà en ligne restent dans la galerie." + if (fichiers.any { !Envois.envoyee(it) }) " Attention : des photos ne sont pas encore en ligne." else "", "Oui, supprimer", { suppression = false }) { nav.accueil(); Stock.supprimer(e) }
}

/** Petite image gardée à côté d'une vidéo : certains téléphones ne savent pas relire une vidéo pendant qu'une autre joue. */
fun petiteImage(f: File) = File(f.parentFile, f.nameWithoutExtension + ".vignette.jpg")

/** Image fixe d'un fichier : la première image pour une vidéo. */
fun lireVignette(f: File, cote: Int): Bitmap? = try {
    if (f.extension == "mp4" && petiteImage(f).exists()) Dessin.lire(petiteImage(f).readBytes(), cote)
    else if (f.extension == "mp4") android.media.MediaMetadataRetriever().let { r -> try { r.setDataSource(f.path); r.getFrameAtTime(0) } finally { r.release() } } else Dessin.lire(f.readBytes(), cote)
} catch (e: Exception) { android.util.Log.e("MPP", "vignette ${f.name}", e); null }

/** Photo, GIF qui bouge ou vidéo qui tourne en boucle. */
@Composable
fun Souvenir(f: File, modifier: Modifier) {
    if (f.extension == "mp4") return androidx.compose.ui.viewinterop.AndroidView({ c -> android.widget.VideoView(c).apply { setVideoPath(f.path); setOnPreparedListener { it.isLooping = true; start() } } }, modifier)
    if (f.extension == "gif" && android.os.Build.VERSION.SDK_INT >= 28) return androidx.compose.ui.viewinterop.AndroidView({ c -> android.widget.ImageView(c).apply {
        scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
        try { val d = android.graphics.ImageDecoder.decodeDrawable(android.graphics.ImageDecoder.createSource(f)); setImageDrawable(d); (d as? android.graphics.drawable.Animatable)?.start() } catch (e: Exception) { }
    } }, modifier)
    val b by produceState<Bitmap?>(null, f) { value = withContext(Dispatchers.IO) { lireVignette(f, 2200) } }
    Box(modifier, Alignment.Center) { b?.let { Image(it.asImageBitmap(), f.name, Modifier.fillMaxSize(), contentScale = ContentScale.Fit) } }
}

@Composable fun Code(lien: String, taille: Int) { val b = remember(lien) { qr(lien) }; Image(b.asImageBitmap(), "QR code", Modifier.size(taille.dp).testTag("qr")) }

@Composable
fun Vignette(f: File, cote: Int, clic: () -> Unit) {
    // Un fichier encore en cours d'écriture s'ouvre à l'essai suivant.
    val b by produceState<Bitmap?>(null, f) { for (essai in 1..5) { value = withContext(Dispatchers.IO) { lireVignette(f, 300) }; android.util.Log.i("MPP", "vignette ${f.name} essai $essai : ${value?.width} ; fil ${Thread.currentThread().name}"); if (value != null) break; kotlinx.coroutines.delay(1000) } }
    Box(Modifier.size(cote.dp).background(Color.LightGray, RoundedCornerShape(8.dp)).clickable(onClick = clic).testTag("vignette")) { b?.let { Image(it.asImageBitmap(), f.name, Modifier.fillMaxSize(), contentScale = ContentScale.Fit) } }
}

@Composable
fun PhotoVue(nav: Navigation, e: Evenement, nom: String) {
    val c = LocalContext.current; val f = File(e.sorties, nom); val portee = rememberCoroutineScope(); var retrait by remember { mutableStateOf(false) }; var erreur by remember { mutableStateOf<String?>(null) }
    Page("Souvenir ${nom.take(3)}", nav) {
        Souvenir(f, Modifier.fillMaxWidth().height(500.dp))
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { Code(Envois.lien(e, f), 180) }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton({ partagerFichier(c, f, Evenement.mime(f)) }) { Text("Envoyer") }
            if (f.extension == "jpg" && Compte.permis("impression")) OutlinedButton({ imprimer(c, f) }) { Text("Imprimer") }
            OutlinedButton({ retrait = true }) { Text("Retirer") }
        }
        Erreur(erreur)
    }
    if (retrait) Confirmer("Retirer ce souvenir ?", "Il disparaît de la galerie et de cette liste.", "Oui, retirer", { retrait = false }) { portee.launch { erreur = Stock.retirer(e, f); if (erreur == null) { Stock.relire(); nav.retour() } } }
}
