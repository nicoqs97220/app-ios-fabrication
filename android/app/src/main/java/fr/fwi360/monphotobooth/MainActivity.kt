package fr.fwi360.monphotobooth

import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.lifecycle.compose.LifecycleResumeEffect
import kotlinx.coroutines.launch

class App : Application() {
    override fun onCreate() { super.onCreate(); Compte.ouvrir(this); Stock.ouvrir(this); Envois.ouvrir(this) }
}

sealed interface Ecran {
    data object Accueil : Ecran
    data class Inscription(val suite: Ecran?) : Ecran
    data object MonCompte : Ecran
    data object Acces : Ecran
    data class Formulaire(val ref: String?) : Ecran
    data class Fiche(val ref: String) : Ecran
    data class Seance(val ref: String, val demo: Boolean = false) : Ecran
    data class Tele(val ref: String) : Ecran
    data class Photographe(val ref: String) : Ecran
    data object Contact : Ecran
    data class Photo(val ref: String, val nom: String) : Ecran
}

class Navigation(evenement: String = "") {
    private val pile = mutableStateListOf<Ecran>(Ecran.Accueil)
    init { if (evenement.isNotEmpty()) pile.add(Ecran.Fiche(evenement)) }
    val haut get() = pile.last()
    /** Événement ouvert, gardé par Android quand il ferme l'application en arrière-plan : on y revient. */
    val evenement: String get() = pile.firstNotNullOfOrNull { (it as? Ecran.Fiche)?.ref } ?: ""
    val racine get() = pile.size == 1
    fun aller(e: Ecran) { pile.add(e) }
    fun remplacer(e: Ecran) { pile.add(e); pile.removeAt(pile.size - 2) }
    fun retour() { if (pile.size > 1) pile.removeAt(pile.size - 1) }
    fun accueil() { while (pile.size > 1) pile.removeAt(pile.size - 1) }
}

class MainActivity : ComponentActivity() {
    /** QR code lu par l'appareil photo du téléphone : la page Internet ouvre l'application avec le code. */
    private fun lienRecu(i: android.content.Intent?) {
        if (BuildConfig.ESSAI) i?.getStringExtra("cable")?.let { AppareilUsb.essai = it }   // faux appareil des essais
        i?.data?.takeIf { it.scheme == "monphotobooth" }?.let { u -> Compte.codeQr(u.toString())?.let { k -> if (!Compte.inscrit || Compte.deconnecte || !k.startsWith("${Compte.identifiant}.")) Compte.qrRecu = k } } }
    override fun onNewIntent(i: android.content.Intent) { super.onNewIntent(i); lienRecu(i) }
    override fun onCreate(b: Bundle?) {
        super.onCreate(b); enableEdgeToEdge(); if (b == null) lienRecu(intent)
        setContent {
            val c = if (isSystemInDarkTheme()) darkColorScheme(primary = Color(0xFFFF8FB4), onPrimary = Color(0xFF4A0024), secondaryContainer = Color(0xFF6E1B40), onSecondaryContainer = Color(0xFFFFD9E3)) else lightColorScheme(primary = Color(0xFFB8246A), onPrimary = Color.White, secondaryContainer = Color(0xFFFFD5E1), onSecondaryContainer = Color(0xFF3E001D), background = Color(0xFFFFF8F8), surface = Color(0xFFFFF8F8), surfaceContainerHighest = Color(0xFFF7E7EB), surfaceVariant = Color(0xFFF7E7EB))
            MaterialTheme(colorScheme = c) { Surface(Modifier.fillMaxSize()) { Contenu() } }
        }
    }
}

@Composable
fun Contenu() {
    val nav = rememberSaveable(saver = Saver({ it.evenement }, { Navigation(it) })) { Navigation() }; val portee = rememberCoroutineScope()
    LifecycleResumeEffect(Unit) { Envois.relancer(); portee.launch { Compte.synchroniser() }; onPauseOrDispose { } }
    LaunchedEffect(Compte.qrRecu) { if (Compte.qrRecu != null) { nav.accueil(); nav.aller(Ecran.Inscription(null)) } }
    BackHandler(!nav.racine) { nav.retour() }
    fun evenement(ref: String) = Stock.evenements.firstOrNull { it.ref == ref }
    when (val e = nav.haut) {
        Ecran.Accueil -> AccueilVue(nav)
        is Ecran.Inscription -> InscriptionVue(nav, e.suite)
        Ecran.MonCompte -> CompteVue(nav)
        Ecran.Acces -> AccesVue(nav)
        is Ecran.Formulaire -> key(e) { FormulaireVue(nav, e.ref?.let(::evenement)) }
        is Ecran.Fiche -> evenement(e.ref)?.let { FicheVue(nav, it) } ?: LaunchedEffect(e) { nav.accueil() }
        is Ecran.Seance -> evenement(e.ref)?.let { SeanceVue(nav, it, e.demo) } ?: LaunchedEffect(e) { nav.accueil() }
        is Ecran.Tele -> evenement(e.ref)?.let { TeleVue(nav, it) } ?: LaunchedEffect(e) { nav.accueil() }
        is Ecran.Photographe -> evenement(e.ref)?.let { PhotographeVue(nav, it) } ?: LaunchedEffect(e) { nav.accueil() }
        Ecran.Contact -> ContactVue(nav)
        is Ecran.Photo -> evenement(e.ref)?.let { PhotoVue(nav, it, e.nom) } ?: LaunchedEffect(e) { nav.accueil() }
    }
}
