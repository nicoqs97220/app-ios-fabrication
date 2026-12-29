package fr.fwi360.monphotobooth

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/** Événements gardés sur l'appareil : evenements/<référence>/evenement.json et sorties/. */
object Stock {
    lateinit var racine: File
    val evenements = mutableStateListOf<Evenement>()
    private const val ATTENTE = ".a-mettre-en-ligne"

    fun ouvrir(c: Context) { racine = File(c.filesDir, "evenements").apply { mkdirs() }; relire() }

    fun relire() {
        val l = racine.listFiles()?.mapNotNull { d -> try { Evenement(d, JSONObject(File(d, "evenement.json").readText())) } catch (e: Exception) { null } }?.sortedByDescending { it.date + it.ref } ?: emptyList()
        evenements.clear(); evenements.addAll(l)
    }

    fun iso(): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date())

    private fun nouvelleReference(date: String): String {
        val jour = try { SimpleDateFormat("yyMMdd", Locale.US).format(SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(date)!!) } catch (e: Exception) { SimpleDateFormat("yyMMdd", Locale.US).format(Date()) }
        val f = SimpleDateFormat("HHmm", Locale.US); val t = System.currentTimeMillis()
        for (i in 0 until 1440) { val r = "MPP-${Compte.identifiant}-$jour-${f.format(Date(t + i * 60000L))}"; if (!File(racine, r).exists()) return r }
        return "MPP-${Compte.identifiant}-$jour-${(1000..9999).random()}"
    }

    /** Réglages de base d'un événement photo, lisibles aussi par l'iPhone et la page PC. */
    fun vierge(): JSONObject = JSONObject("""{"nom":"","date":"${SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())}","capture":{"duree_s":9,"fps_conseille":240,"compte_a_rebours_s":5,"annonce":true},
        "montage":{"debut_s":0,"segments":[{"duree_s":3,"vitesse":1},{"duree_s":3,"vitesse":0.25},{"duree_s":"reste","vitesse":1}],"boomerang":true},
        "cadrage":{"rotation_camera":0,"zoom":1,"decalage_x":0,"decalage_y":0},"sortie":{"largeur":1080,"hauteur":1920,"fps":30,"qualite":"moyenne"},"types":["photo"],"format_photo":"ecran"}""")

    fun enregistrer(j: JSONObject, existant: Evenement?, fondPhoto: ByteArray?, fondDerriere: ByteArray?): Evenement {
        val ref = existant?.ref ?: nouvelleReference(j.optString("date"))
        val d = File(racine, ref).apply { mkdirs() }
        j.put("reference", ref).put("galerie_id", ref)
        if (!j.has("cree_le")) j.put("cree_le", iso())
        fondPhoto?.let { Reseau.ecrire(File(d, "fond-photo.jpg"), it) }
        fondDerriere?.let { Reseau.ecrire(File(d, Evenement.FOND_DERRIERE), it) }
        if (File(d, "fond-photo.jpg").exists()) j.put("fond_photo", "fond-photo.jpg")
        if (File(d, Evenement.FOND_DERRIERE).exists()) j.put("fond_derriere_image", Evenement.FOND_DERRIERE)
        Reseau.ecrire(File(d, "evenement.json"), j.toString(2).toByteArray())
        File(d, ATTENTE).writeText(UUID.randomUUID().toString())
        relire(); Envois.relancer()
        return evenements.first { it.ref == ref }
    }

    fun supprimer(e: Evenement) { e.dossier.deleteRecursively(); relire() }

    /** La photo sort de l'événement et de la galerie, mais compte toujours dans le forfait de numéros. */
    suspend fun retirer(e: Evenement, f: File): String? = withContext(Dispatchers.IO) {
        try {
            if (Envois.envoyee(f)) {
                val (s, _) = Reseau.envoyer("POST", "${BuildConfig.SERVEUR}/ev/${Compte.cle}/retirer/${e.ref}/${f.name}", ByteArray(0), "application/json")
                if (s != 200) return@withContext "La galerie n'a pas retiré la photo ($s) : réessaie."
            }
            val r = File(e.dossier, "retirees").apply { mkdirs() }
            check(f.renameTo(File(r, f.name))) { "Photo impossible à retirer." }
            Envois.repere(f).delete(); petiteImage(f).delete(); null
        } catch (x: java.io.IOException) { "Pas de réseau : réessaie dans un instant." } catch (x: Exception) { x.message }
    }

    fun aEnvoyer(e: Evenement) = File(e.dossier, ATTENTE).exists()

    /** Le même fichier que l'iPhone et la page PC, avec les images dedans. */
    fun mettreEnLigne(e: Evenement) {
        val attente = File(e.dossier, ATTENTE); val version = attente.readText()
        val j = JSONObject(File(e.dossier, "evenement.json").readText()); val m = iso()
        File(e.dossier, "fond-photo.jpg").takeIf { it.exists() }?.let { j.put("fond_photo_base64", Base64.encodeToString(it.readBytes(), Base64.NO_WRAP)) }
        File(e.dossier, Evenement.FOND_DERRIERE).takeIf { it.exists() }?.let { j.put("fond_derriere_base64", Base64.encodeToString(it.readBytes(), Base64.NO_WRAP)) }
        j.put("modifie_le", m).put("origine", "Android")
        val r = JSONObject().put("nom", e.nom).put("date", e.date).put("cree_le", j.optString("cree_le")).put("modifie_le", m).put("origine", "Android")
        val (s, t) = Reseau.envoyer("PUT", "${BuildConfig.SERVEUR}/ev/${Compte.cle}/${e.ref}", j.toString().toByteArray(), "application/json", mapOf("X-Resume" to Uri.encode(r.toString())))
        if (s != 200) throw ErreurServeur(s, t)
        if (attente.readText() == version) attente.delete()
    }

    fun reponses(e: Evenement): JSONArray = try { JSONArray(File(e.dossier, "reponses.json").readText()) } catch (x: Exception) { JSONArray() }
    fun ajouterReponse(e: Evenement, photo: File, r: Map<String, String>) {
        val lignes = JSONArray(e.questions.filter { !r[it.id].isNullOrBlank() }.map { JSONObject().put("question", it.texte).put("reponse", r[it.id]!!.trim()) })
        if (lignes.length() == 0) return
        val l = reponses(e).put(JSONObject().put("id", UUID.randomUUID().toString()).put("date", iso()).put("fichier", photo.name).put("lignes", lignes))
        Reseau.ecrire(File(e.dossier, "reponses.json"), l.toString().toByteArray())
    }

    /** Tableau pour Excel : une ligne par invité, une colonne par question. */
    fun csv(e: Evenement): File {
        val l = reponses(e).objets(); val qs = l.flatMap { it.optJSONArray("lignes").objets().map { x -> x.optString("question") } }.distinct()
        fun champ(s: String) = "\"" + (if (s.firstOrNull() in listOf('=', '+', '-', '@', '\t')) "'$s" else s).replace("\"", "\"\"") + "\""
        val t = StringBuilder("\uFEFF").append((listOf("Date", "Photo") + qs).joinToString(";") { champ(it) }).append("\r\n")
        for (r in l) { val x = r.optJSONArray("lignes").objets(); t.append((listOf(r.optString("date"), r.optString("fichier")) + qs.map { q -> x.firstOrNull { it.optString("question") == q }?.optString("reponse") ?: "" }).joinToString(";") { champ(it) }).append("\r\n") }
        return File(e.dossier, "Reponses-${e.ref}.csv").apply { writeText(t.toString()) }
    }
}

/** Envois vers la galerie : gardés tant que le réseau manque, repris tout seuls. */
object Envois {
    private val portee = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var travail: Job? = null
    var attente by mutableStateOf(0); private set
    var erreur by mutableStateOf<String?>(null); private set
    var tour by mutableStateOf(0); private set

    fun ouvrir(c: Context) {
        val cm = c.getSystemService(ConnectivityManager::class.java)
        try { cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() { override fun onAvailable(n: Network) = relancer() }) } catch (e: Exception) { }
        relancer()
    }

    fun repere(f: File) = File(f.parentFile, f.nameWithoutExtension + ".galerie.json")
    fun envoyee(f: File) = repere(f).exists()
    fun lien(e: Evenement, f: File) = "${BuildConfig.SERVEUR}/v/${e.ref}/${f.name}"

    @Synchronized fun relancer() {
        if (!Compte.inscrit) return
        if (travail?.isActive == true) { aRefaire = true; return }
        travail = portee.launch {
            while (isActive) {
                aRefaire = false
                val ok = passe()
                if (aRefaire) continue
                if (ok) break
                delay(30_000)   // plus de réseau ou durée terminée : on réessaie plus tard
            }
        }
    }
    @Volatile private var aRefaire = false

    private suspend fun passe(): Boolean {
        val l = withContext(Dispatchers.Main) { Stock.evenements.toList() }
        val photos = l.flatMap { e -> e.fichiers.reversed().filter { !envoyee(it) }.map { e to it } }
        noter(photos.size, erreur)
        try {
            for (e in l) if (Stock.aEnvoyer(e)) Stock.mettreEnLigne(e)
            photos.forEachIndexed { i, (e, f) ->
                if (f.exists()) {
                    val (s, t) = Reseau.envoyer("PUT", "${BuildConfig.SERVEUR}/envoi/${Compte.cle}/${e.ref}/${f.name}", f.readBytes(), Evenement.mime(f), mapOf("X-Evenement-Nom" to Uri.encode(e.nom)))
                    if (s != 200) throw ErreurServeur(s, try { JSONObject(t).optString("erreur") } catch (x: Exception) { t.take(120) })
                    repere(f).writeText(t)
                }
                noter(photos.size - i - 1, null)
            }
            noter(0, null); return true
        } catch (e: ErreurServeur) { noter(attente, "Envoi refusé (${e.code}) : ${e.message}") } catch (e: Exception) { noter(attente, "En attente de réseau") }
        return false
    }

    private suspend fun noter(n: Int, e: String?) = withContext(Dispatchers.Main) { attente = n; erreur = e; tour++ }
}
