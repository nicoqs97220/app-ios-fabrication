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
import java.util.UUID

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
        fin = p.getLong("fin", 0); coupe = p.getBoolean("coupe", false); cle = p.getString("cle", null)
        reglages = try { JSONObject(p.getString("reglages", "{}")!!) } catch (e: Exception) { JSONObject() }
    }

    val inscrit get() = identifiant != null && cle != null
    /** Les photos demandent une durée en cours ; préparer un événement reste gratuit. */
    val ouvert get() = inscrit && !coupe && fin > System.currentTimeMillis()
    val reference get() = "MPP-" + (identifiant ?: "").uppercase()
    fun permis(quoi: String) = reglages.optBoolean(quoi, true)
    val photosMax get() = reglages.optInt("photos_max", 0)
    val message: String get() = reglages.optString("message")

    private val appareil: String get() = p.getString("appareil", null) ?: UUID.randomUUID().toString().replace("-", "").take(16).also { p.edit().putString("appareil", it).apply() }

    private suspend fun appeler(quoi: String, corps: JSONObject): JSONObject = withContext(Dispatchers.IO) {
        corps.put("appareil", appareil).put("modele", "Android " + Build.MODEL)
        val (statut, texte) = Reseau.envoyer("POST", "${BuildConfig.SERVEUR}/client/$quoi", corps.toString().toByteArray(), "application/json")
        val j = try { JSONObject(texte) } catch (e: Exception) { throw ErreurServeur(statut, "Réponse inattendue du serveur.") }
        if (!j.optBoolean("ok")) {
            if (statut == 401 && quoi == "etat") withContext(Dispatchers.Main) { deconnecte = true }
            throw ErreurServeur(statut, j.optString("erreur").ifEmpty { "Réponse inattendue du serveur." })
        }
        j
    }

    private suspend fun garder(j: JSONObject, nouveau: String?) = withContext(Dispatchers.Main) {
        identifiant = j.texteOuNul("identifiant"); pseudo = j.texteOuNul("pseudo") ?: identifiant; nom = j.texteOuNul("nom"); fin = j.optLong("fin", 0); coupe = j.optBoolean("coupe"); deconnecte = false
        j.optJSONObject("reglages")?.let { reglages = it }
        nouveau?.let { code = it }
        j.texteOuNul("cle")?.let { cle = it }
        p.edit().putString("identifiant", identifiant).putString("pseudo", pseudo).putString("nom", nom).putString("code", code).putLong("fin", fin).putBoolean("coupe", coupe)
            .putString("cle", cle).putString("reglages", reglages.toString()).apply()
        Envois.relancer()
    }

    suspend fun inscrire(nom: String, mail: String, telephone: String, date: String): String? = essai {
        val j = appeler("inscription", JSONObject().put("nom", nom).put("mail", mail).put("telephone", telephone).put("date_fete", date))
        garder(j, j.texteOuNul("code"))
    }
    suspend fun connecter(identifiant: String, code: String): String? = essai { garder(appeler("connexion", JSONObject().put("identifiant", identifiant).put("code", code)), code) ; synchroniser() }
    suspend fun modifier(identifiant: String, code: String): String? = essai { val j = appeler("modifier", JSONObject().put("cle", cle ?: "").put("pseudo", identifiant).put("code", code)); garder(j, j.texteOuNul("code")) }
    suspend fun supprimer(): String? = essai {
        appeler("supprimer", JSONObject().put("cle", cle ?: ""))
        withContext(Dispatchers.Main) { identifiant = null; pseudo = null; code = null; nom = null; fin = 0; coupe = false; cle = null; p.edit().clear().apply() }
    }

    private suspend fun essai(f: suspend () -> Unit): String? = try { f(); null } catch (e: ErreurServeur) { e.message } catch (e: java.io.IOException) { "Pas de réseau : réessaie dans un instant." } catch (e: Exception) { e.message ?: "Erreur inconnue." }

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
