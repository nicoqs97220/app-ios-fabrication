package fr.fwi360.monphotobooth

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

class ErreurServeur(val code: Int, message: String) : Exception(message)

/** Compte du client : le même que sur iPhone (même identifiant, même mot de passe, même référence). */
object Compte {
    private lateinit var p: SharedPreferences
    var identifiant by mutableStateOf<String?>(null); private set
    var pseudo by mutableStateOf<String?>(null); private set
    var code by mutableStateOf<String?>(null); private set
    var nom by mutableStateOf<String?>(null); private set
    var fin by mutableStateOf(0L); private set
    var coupe by mutableStateOf(false); private set
    var deconnecte by mutableStateOf(false); private set
    var reglages by mutableStateOf(JSONObject()); private set
    var cle: String? = null; private set

    fun ouvrir(c: Context) {
        p = c.getSharedPreferences("client", Context.MODE_PRIVATE)
        identifiant = p.getString("identifiant", null); pseudo = p.getString("pseudo", null); code = p.getString("code", null); nom = p.getString("nom", null)
        fin = p.getLong("fin", 0); coupe = p.getBoolean("coupe", false); verrou = p.getBoolean("verrou", false); qr = p.getString("qr", "")!!; demos = p.getInt("demos", 0); identifiantAppareil = android.provider.Settings.Secure.getString(c.contentResolver, android.provider.Settings.Secure.ANDROID_ID) ?: ""; cle = p.getString("cle", null)
        reglages = try { JSONObject(p.getString("reglages", "{}")!!) } catch (e: Exception) { JSONObject() }
    }

    /** Compte bloqué : ouvert sur plus de 2 appareils. */
    var verrou by mutableStateOf(false); private set
    var appareils by mutableStateOf<List<Pair<String, Long>>>(emptyList()); private set
    var maxAppareils by mutableStateOf(2); private set
    /** Lien du QR code de connexion (vide : désactivé par 360 FWI). */
    var qr by mutableStateOf(""); private set
    /** 3e appareil : le serveur prévient avant de bloquer tout le compte. */
    var avertissement by mutableStateOf<String?>(null)
    /** QR reçu en ouvrant l'application depuis l'appareil photo. */
    var qrRecu by mutableStateOf<String?>(null)
    val texteArret get() = if (verrou) "Compte bloqué : ouvert sur plus de $maxAppareils appareils. Contacte 360 FWI." else "Accès arrêté : contacte 360 FWI"

    val inscrit get() = identifiant != null && cle != null
    /** Les photos demandent une durée en cours ; préparer un événement reste gratuit. */
    val ouvert get() = inscrit && !coupe && fin > System.currentTimeMillis()
    val reference get() = "MPP-" + (identifiant ?: "").uppercase()
    fun permis(quoi: String) = reglages.optBoolean(quoi, true)
    val photosMax get() = reglages.optInt("photos_max", 0)
    val message: String get() = reglages.optString("message")

    // Le même après une réinstallation : elle ne compte pas comme un nouvel appareil.
    private var identifiantAppareil = ""
    private val appareil: String get() = p.getString("appareil", null) ?: identifiantAppareil.lowercase().filter { it in "0123456789abcdef" }.padStart(16, '0').takeLast(16)
        .let { a -> if (a.all { it == '0' }) java.util.UUID.randomUUID().toString().replace("-", "").take(16) else a }.also { p.edit().putString("appareil", it).apply() }

    private suspend fun appeler(quoi: String, corps: JSONObject): JSONObject = withContext(Dispatchers.IO) {
        corps.put("appareil", appareil).put("modele", "Android " + Build.MODEL)
        val (statut, texte) = Reseau.envoyer("POST", "${BuildConfig.SERVEUR}/client/$quoi", corps.toString().toByteArray(), "application/json")
        val j = try { JSONObject(texte) } catch (e: Exception) { throw ErreurServeur(statut, "Réponse inattendue du serveur.") }
        if (!j.optBoolean("ok")) {
            if (statut == 401 && quoi == "etat") withContext(Dispatchers.Main) { deconnecte = true }
            if (j.optBoolean("avertissement")) withContext(Dispatchers.Main) { avertissement = j.optString("erreur") }
            throw ErreurServeur(statut, j.optString("erreur").ifEmpty { "Réponse inattendue du serveur." })
        }
        j
    }

    private suspend fun garder(j: JSONObject, nouveau: String?) = withContext(Dispatchers.Main) {
        identifiant = j.texteOuNul("identifiant"); pseudo = j.texteOuNul("pseudo") ?: identifiant; nom = j.texteOuNul("nom"); fin = j.optLong("fin", 0); coupe = j.optBoolean("coupe"); deconnecte = false
        verrou = j.optBoolean("verrou"); maxAppareils = j.optInt("max_appareils", 2); if (j.has("qr")) qr = j.texteOuNul("qr") ?: ""
        j.optJSONArray("appareils")?.let { l -> appareils = l.objets().map { it.optString("modele", "Appareil") to it.optLong("vu") } }
        j.optJSONObject("reglages")?.let { reglages = it }
        nouveau?.let { code = it }
        j.texteOuNul("cle")?.let { cle = it }
        p.edit().putString("identifiant", identifiant).putString("pseudo", pseudo).putString("nom", nom).putString("code", code).putLong("fin", fin).putBoolean("coupe", coupe).putBoolean("verrou", verrou).putString("qr", qr)
            .putString("cle", cle).putString("reglages", reglages.toString()).apply()
        Envois.relancer()
    }

    suspend fun inscrire(nom: String, mail: String, telephone: String, date: String): String? = essai {
        val j = appeler("inscription", JSONObject().put("nom", nom).put("mail", mail).put("telephone", telephone).put("date_fete", date))
        garder(j, j.texteOuNul("code"))
    }
    suspend fun connecter(identifiant: String, code: String, continuer: Boolean = false): String? = essai { garder(appeler("connexion", JSONObject().put("identifiant", identifiant).put("code", code).put("continuer", continuer)), code) ; synchroniser() }
    /** Connexion avec le QR code donné par 360 FWI. */
    suspend fun connecterQr(q: String, continuer: Boolean = false): String? = essai { val j = appeler("connexion", JSONObject().put("qr", q).put("continuer", continuer)); garder(j, j.texteOuNul("code")); synchroniser() }
    /** Le code du QR : lien de la page, lien de l'application, ou le code seul. */
    fun codeQr(t: String): String? = t.trim().substringAfterLast('#').substringAfterLast('/').takeIf { Regex("[a-z0-9]{6}\\.[a-z0-9]{24}").matches(it) }
    suspend fun ecrire(t: String): String? = essai { appeler("message", JSONObject().put("cle", cle ?: "").put("texte", t).put("version", "Android " + BuildConfig.VERSION_NAME)) }

    /** Nombre de démos faites sur cet appareil. */
    var demos by mutableStateOf(0); private set
    val demoPossible get() = inscrit && !coupe && demos < Demo.MAX
    fun demoFaite() { demos++; p.edit().putInt("demos", demos).apply() }
    /** Met la photo de démo en ligne 24 h et renvoie son lien pour le QR code. */
    suspend fun lienDemo(image: ByteArray): String? = try { appeler("demo", JSONObject().put("cle", cle ?: "").put("image", android.util.Base64.encodeToString(image, android.util.Base64.NO_WRAP))).texteOuNul("lien") } catch (e: ErreurServeur) { null } catch (e: java.io.IOException) { null }
    suspend fun modifier(identifiant: String, code: String): String? = essai { val j = appeler("modifier", JSONObject().put("cle", cle ?: "").put("pseudo", identifiant).put("code", code)); garder(j, j.texteOuNul("code")) }
    suspend fun supprimer(): String? = essai {
        appeler("supprimer", JSONObject().put("cle", cle ?: ""))
        withContext(Dispatchers.Main) { identifiant = null; pseudo = null; code = null; nom = null; fin = 0; coupe = false; verrou = false; qr = ""; appareils = emptyList(); cle = null; p.edit().clear().putInt("demos", demos).apply() }
    }

    private suspend fun essai(f: suspend () -> Unit): String? = try { f(); null } catch (e: ErreurServeur) { e.message } catch (e: java.io.IOException) { "Pas de réseau : réessaie dans un instant." } catch (e: Exception) { android.util.Log.e("MPP", "compte", e); e.message ?: "Erreur inconnue." }

    /** L'état part à 360 FWI ; la fin de l'accès en revient. Sans réseau, l'accès gardé sur le téléphone continue. */
    suspend fun synchroniser() {
        if (!inscrit) return
        try {
            val fetes = JSONArray(Stock.evenements.map { e -> JSONObject().put("ref", e.ref).put("nom", e.nom).put("date", e.date).put("photos", e.photos.size).put("forfait", e.forfait) })
            garder(appeler("etat", JSONObject().put("cle", cle).put("version", "Android " + BuildConfig.VERSION_NAME).put("attente", Envois.attente).put("fetes", fetes).put("problemes", JSONArray()).put("achats", JSONArray())), null)
        } catch (e: Exception) { }
    }
}

object Reseau {
    fun envoyer(methode: String, adresse: String, corps: ByteArray?, type: String, entetes: Map<String, String> = emptyMap()): Pair<Int, String> {
        val c = URL(adresse).openConnection() as HttpURLConnection
        try {
            c.requestMethod = methode; c.connectTimeout = 20000; c.readTimeout = 120000
            for ((k, v) in entetes) c.setRequestProperty(k, v)
            if (corps != null) { c.doOutput = true; c.setRequestProperty("content-type", type); c.setFixedLengthStreamingMode(corps.size); c.outputStream.use { it.write(corps) } }
            val s = c.responseCode
            return s to ((if (s < 400) c.inputStream else c.errorStream)?.bufferedReader()?.use { it.readText() } ?: "")
        } finally { c.disconnect() }
    }

    /** Durées et prix, tels que réglés par 360 FWI. */
    suspend fun tarifs(): List<Pair<String, Double?>> = withContext(Dispatchers.IO) {
        try { JSONObject(envoyer("GET", "${BuildConfig.SERVEUR}/tarifs", null, "").second).optJSONArray("durees").objets().map { it.optString("titre") to it.optDouble("prix").takeIf { p -> !p.isNaN() } } } catch (e: Exception) { emptyList() }
    }

    fun ecrire(f: File, d: ByteArray) { val t = File(f.path + ".partiel"); t.writeBytes(d); check(t.renameTo(f)) { "Enregistrement impossible." } }
}
