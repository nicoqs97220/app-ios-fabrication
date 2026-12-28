package fr.fwi360.monphotobooth

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.*
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.*
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Prend une photo JPEG en mémoire. */
private suspend fun ImageCapture.prendre(c: Context): ByteArray = suspendCancellableCoroutine { k ->
    val o = ByteArrayOutputStream()
    // Le texte des vêtements et des pancartes reste lisible, même avec l'appareil avant.
    val r = ImageCapture.OutputFileOptions.Builder(o).setMetadata(ImageCapture.Metadata().apply { isReversedHorizontal = false }).build()
    takePicture(r, ContextCompat.getMainExecutor(c), object : ImageCapture.OnImageSavedCallback {
        override fun onImageSaved(x: ImageCapture.OutputFileResults) { if (k.isActive) k.resume(o.toByteArray()) }
        override fun onError(x: ImageCaptureException) { if (k.isActive) k.resumeWithException(x) }
    })
}

private enum class Etape { PRET, POSE, CALCUL, QUESTIONS, FINI }

@Composable
fun SeanceVue(nav: Navigation, e: Evenement) {
    val c = LocalContext.current; val vie = LocalLifecycleOwner.current; val portee = rememberCoroutineScope()
    var permis by remember { mutableStateOf(ContextCompat.checkSelfPermission(c, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    val demande = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { permis = it }
    var avant by remember { mutableStateOf(true) }; var etape by remember { mutableStateOf(Etape.PRET) }; var reste by remember { mutableStateOf(0) }; var pose by remember { mutableStateOf(1) }
    var photo by remember { mutableStateOf<File?>(null) }; val types = remember(e) { e.types }; var type by remember { mutableStateOf(types.firstOrNull() ?: "photo") }; var remarques by remember { mutableStateOf<List<String>>(emptyList()) }; var erreur by remember { mutableStateOf<String?>(null) }
    val capture = remember { ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY).build() }; val vue = remember { PreviewView(c).apply { scaleType = PreviewView.ScaleType.FILL_CENTER; implementationMode = PreviewView.ImplementationMode.COMPATIBLE } }
    val st = remember(e) { e.style }; val questions = remember(e) { e.questions.filter { it.valable } }

    LaunchedEffect(Unit) { if (!permis) demande.launch(Manifest.permission.CAMERA) }
    // L'écran reste allumé pendant toute la séance.
    DisposableEffect(Unit) { val f = (c as? ComponentActivity)?.window; f?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON); onDispose { f?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) } }
    LaunchedEffect(permis, avant) {
        if (!permis) return@LaunchedEffect
        // Un appareil photo encore occupé répond souvent quelques secondes plus tard : on réessaie avant de le dire.
        for (essai in 1..5) try {
            val f = withContext(Dispatchers.IO) { ProcessCameraProvider.getInstance(c).get() }
            val voulu = if (avant) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
            val autre = if (avant) CameraSelector.DEFAULT_BACK_CAMERA else CameraSelector.DEFAULT_FRONT_CAMERA
            withContext(Dispatchers.Main) { f.unbindAll(); f.bindToLifecycle(vie, if (f.hasCamera(voulu)) voulu else autre, Preview.Builder().build().also { it.surfaceProvider = vue.surfaceProvider }, capture) }
            erreur = null; break
        } catch (x: CancellationException) { throw x } catch (x: Exception) {
            android.util.Log.e("MPP", "ouverture $essai", x)
            if (essai == 5) erreur = "L'appareil photo ne répond pas : ferme les autres applications qui l'utilisent et réessaie." else delay(2500)
        }
    }
    // On ne déclenche que lorsque l'image arrive vraiment à l'écran.
    var image by remember { mutableStateOf(false) }
    DisposableEffect(vie) { val o = androidx.lifecycle.Observer<PreviewView.StreamState> { image = it == PreviewView.StreamState.STREAMING }; vue.previewStreamState.observe(vie, o); onDispose { vue.previewStreamState.removeObserver(o) } }
    DisposableEffect(Unit) { onDispose { try { ProcessCameraProvider.getInstance(c).get().unbindAll() } catch (x: Exception) { } } }

    var enregistre by remember { mutableStateOf(false) }
    fun lancer() {
        erreur = null; etape = Etape.POSE
        portee.launch(Dispatchers.Main) {
            try {
                val prises = mutableListOf<ByteArray>()
                if (type != "photo") {
                    for (s in 5 downTo 1) { reste = s; delay(1000) }
                    reste = 0; enregistre = true
                    val rafale = mutableListOf<Bitmap>(); val large = if (type == "gif") 480 else 720
                    try {
                        val t0 = System.nanoTime()
                        while (rafale.size < Animation.IMAGES) {
                            vue.bitmap?.let { b -> rafale += if (b.width > large) Bitmap.createScaledBitmap(b, large, b.height * large / b.width, true) else b }
                            check(System.nanoTime() - t0 < 12_000_000_000L) { "l'appareil photo ne donne pas d'images." }
                            delay(maxOf(5L, rafale.size * Animation.PAS - (System.nanoTime() - t0) / 1_000_000))
                        }
                    } finally { enregistre = false }
                    etape = Etape.CALCUL
                    val f = e.nouveauFichier(type)
                    withContext(Dispatchers.Default) {
                        val l = Animation.allerRetour(Animation.habiller(rafale, st, large, avant))
                        if (type == "gif") Animation.gif(l, 8, f) else { petiteImage(f).outputStream().use { l[0].compress(Bitmap.CompressFormat.JPEG, 85, it) }; Animation.mp4(l, 20, f) }
                    }
                    remarques = emptyList(); photo = f; Envois.relancer(); etape = if (questions.isEmpty()) Etape.FINI else Etape.QUESTIONS
                    return@launch
                }
                for (n in 1..st.format.poses) {
                    pose = n
                    for (s in (if (n == 1) 5 else 4) downTo 1) { reste = s; delay(1000) }
                    reste = 0; 
                    // Un appareil photo bloqué ne doit pas figer l'écran : au bout de 20 secondes, on le dit.
                    prises += withTimeoutOrNull(20_000) { capture.prendre(c) } ?: error("l'appareil photo n'a pas répondu, réessaie.")
                }
                etape = Etape.CALCUL
                val f = e.nouveauFichier("photo")
                remarques = withContext(Dispatchers.Default) { Dessin.composer(prises, st, f) }; photo = f; Envois.relancer()
                etape = if (questions.isEmpty()) Etape.FINI else Etape.QUESTIONS
            } catch (x: CancellationException) { throw x } catch (x: Exception) { android.util.Log.e("MPP", "prise", x); erreur = "La photo n'a pas pu être prise : ${x.message ?: "réessaie"}"; etape = Etape.PRET }
        }
    }
    fun suivante() { photo = null; remarques = emptyList(); etape = Etape.PRET }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        when (etape) {
            Etape.PRET, Etape.POSE, Etape.CALCUL -> {
                if (permis) AndroidView({ vue }, Modifier.fillMaxSize())
                if (etape == Etape.POSE) Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
                    if (enregistre) Text("Bougez !", color = Color.White, fontSize = 48.sp, fontWeight = FontWeight.Black, modifier = Modifier.background(Color(0xCCB00020)).padding(12.dp))
                    if (type == "photo" && st.format.poses > 1) Text("Photo $pose sur ${st.format.poses}", color = Color.White, fontSize = 28.sp, modifier = Modifier.background(Color(0x99000000)).padding(8.dp))
                    if (reste > 0) Text("$reste", color = Color.White, fontSize = 190.sp, fontWeight = FontWeight.Black)
                }
                if (etape == Etape.CALCUL) Column(Modifier.fillMaxSize().background(Color(0xCC000000)), Arrangement.Center, Alignment.CenterHorizontally) { CircularProgressIndicator(); Spacer(Modifier.height(16.dp)); Text(if (type == "photo") "Je prépare ta photo…" else "Je prépare ton animation…", color = Color.White, fontSize = 22.sp) }
                if (etape == Etape.PRET) {
                    Row(Modifier.fillMaxWidth().statusBarsPadding().padding(12.dp), Arrangement.SpaceBetween) {
                        FilledTonalIconButton({ nav.retour() }) { Icon(Icons.Filled.Close, "Fermer") }
                        FilledTonalIconButton({ avant = !avant }) { Icon(Icons.Filled.Cameraswitch, "Changer d'appareil photo") }
                    }
                    Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        erreur?.let { Text(it, color = Color.White, modifier = Modifier.background(Color(0xCCB00020)).padding(10.dp)) }
                        if (!permis) { Text("Autorise l'appareil photo pour faire les photos.", color = Color.White); Button({ demande.launch(Manifest.permission.CAMERA) }) { Text("Autoriser") } }
                        else if (types.size > 1) Row(Modifier.background(Color(0x99000000), androidx.compose.foundation.shape.RoundedCornerShape(12.dp)).padding(horizontal = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            for (t in types) FilterChip(t == type, { type = t }, { Text(Evenement.TYPES[t]!!) }, colors = FilterChipDefaults.filterChipColors(labelColor = Color.White))
                        }
                        if (permis) Button(::lancer, Modifier.fillMaxWidth().height(72.dp).testTag("declencher"), enabled = image, colors = ButtonDefaults.buttonColors(disabledContainerColor = Color(0xFF555555), disabledContentColor = Color.White)) { Text(if (!image) "J'ouvre l'appareil photo…" else if (type == "photo") "Prendre la photo" else "Lancer le ${Evenement.TYPES[type]}", fontSize = 24.sp) }
                    }
                }
            }
            Etape.QUESTIONS -> Surface(Modifier.fillMaxSize()) { QuestionnaireVue(questions, { r -> photo?.let { Stock.ajouterReponse(e, it, r) }; etape = Etape.FINI }) { etape = Etape.FINI } }
            Etape.FINI -> Surface(Modifier.fillMaxSize()) {
                Column(Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp).testTag("resultat"), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    photo?.let { Souvenir(it, Modifier.weight(1f).fillMaxWidth()) } ?: Spacer(Modifier.weight(1f))
                    for (r in remarques) Note(r)
                    photo?.let { f ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            Code(Envois.lien(e, f), 150)
                            Column { Text("Scanne pour récupérer ton souvenir", fontWeight = FontWeight.Bold); val pret = remember(Envois.tour, f) { Envois.envoyee(f) }; Note(if (pret) "C'est en ligne." else "Envoi en cours : le lien marche dès que c'est fini.") }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton({ partagerFichier(c, f, Evenement.mime(f)) }) { Text("Envoyer") }
                            if (f.extension == "jpg" && Compte.permis("impression")) OutlinedButton({ imprimer(c, f) }) { Text("Imprimer") }
                        }
                    }
                    Grand("Suivant") { val plein = e.forfait > 0 && e.photos.size >= e.forfait || Compte.photosMax > 0 && e.photos.size >= Compte.photosMax; if (plein && types.none { it != "photo" } || !Compte.ouvert) nav.retour() else suivante() }
                }
            }
        }
    }
}

@Composable
private fun QuestionnaireVue(questions: List<Question>, valider: (Map<String, String>) -> Unit, passer: () -> Unit) {
    val r = remember { mutableStateMapOf<String, String>() }
    Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Text("Avant de récupérer ton souvenir", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        for (q in questions) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(q.texte + if (q.obligatoire) " *" else "", style = MaterialTheme.typography.titleMedium)
            when (q.genre) {
                "choix" -> Choix(q.choix.map { it to it }, r[q.id] ?: "") { r[q.id] = it }
                "note" -> Choix((1..5).map { "$it" to "$it" }, r[q.id] ?: "") { r[q.id] = it }
                "mail" -> Champ(r[q.id] ?: "", "Adresse mail", KeyboardType.Email) { r[q.id] = it }
                "telephone" -> Champ(r[q.id] ?: "", "Téléphone", KeyboardType.Phone) { r[q.id] = it }
                else -> Champ(r[q.id] ?: "", "Ta réponse", lignes = 4) { r[q.id] = it }
            }
        }
        Grand("Valider", questions.all { it.accepte(r[it.id] ?: "") }) { valider(r.toMap()) }
        if (questions.none { it.obligatoire }) OutlinedButton(passer, Modifier.fillMaxWidth()) { Text("Passer") }
    }
}
