package fr.fwi360.monphotobooth

import android.graphics.RectF
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

/** Mêmes formats, mêmes calculs et mêmes noms que sur iPhone et sur la page PC (Modeles/Evenement.swift). */
enum class Format(val cle: String, val titre: String, val court: String, val l: Int, val h: Int, val poses: Int, val marge: Float, val bas: Float, val colonnes: Int) {
    ECRAN("ecran", "Écran 9:16", "Écran", 1080, 1920, 1, 60f, 220f, 1),
    V10X15("vertical10x15", "10×15 vertical", "10×15", 1200, 1800, 1, 60f, 220f, 1),
    H15X10("horizontal15x10", "15×10 horizontal", "15×10", 1800, 1200, 1, 60f, 220f, 1),
    BANDE2("bandelette2", "Bandelette 5×15, 2 photos", "Bandelette 2", 600, 1800, 2, 30f, 300f, 1),
    BANDE3("bandelette3", "Bandelette 5×15, 3 photos", "Bandelette 3", 600, 1800, 3, 30f, 300f, 1),
    BANDE4("bandelette4", "Bandelette 5×15, 4 photos", "Bandelette 4", 600, 1800, 4, 30f, 220f, 1),
    DUO("duo10x15", "Duo 10×15, 2 photos", "Duo", 1200, 1800, 2, 50f, 230f, 1),
    GRILLE("grille10x15", "Grille 10×15, 4 photos", "Grille 4", 1200, 1800, 4, 40f, 220f, 2);

    fun emplacements(d: Decor): List<RectF> {
        val L = l.toFloat(); val H = h.toFloat()
        if (poses == 1 && !d.marge) return listOf(RectF(0f, 0f, L, H))
        val lignes = (poses / colonnes).toFloat(); val c = colonnes.toFloat()
        val dl = L - 2 * marge; val dh = H - marge - bas
        fun borne(v: Float, a: Float, b: Float) = minOf(maxOf(a, b), maxOf(a, v))
        fun ecart(dispo: Float, n: Float) = if (n > 1) minOf(d.photoE * marge, 0.7f * dispo / (n - 1) + 0.3f * marge) else 0f
        val ex = ecart(dl, c); val ey = ecart(dh, lignes)
        val pl = minOf((dl - (c - 1) * marge) / c * d.photoL, (dl - (c - 1) * ex) / c)
        val ph = minOf((dh - (lignes - 1) * marge) / lignes * d.photoH, (dh - (lignes - 1) * ey) / lignes)
        val gl = c * pl + (c - 1) * ex; val gh = lignes * ph + (lignes - 1) * ey; val b = marge / 2
        val x0 = borne((L - gl) / 2 + d.photoX * L, b, L - gl - b)
        val y0 = borne(marge + (dh - gh) / 2 + d.photoY * H, b, H - gh - b)
        return (0 until poses).map { i ->
            val p = d.photoPos.getOrNull(i) ?: (0f to 0f)
            val x = borne(x0 + (i % colonnes) * (pl + ex) + p.first * L, b, L - pl - b)
            val y = borne(y0 + (i / colonnes) * (ph + ey) + p.second * H, b, H - ph - b)
            RectF(x, y, x + pl, y + ph)
        }
    }

    fun bandeTexte(surPhoto: Boolean): RectF {
        val haut = if (surPhoto) h - 240f else emplacements(Decor(marge = true)).maxOf { it.bottom }
        return RectF(l * 0.05f, haut, l * 0.95f, h.toFloat())
    }

    companion object { fun de(s: String?) = entries.firstOrNull { it.cle == s } ?: ECRAN }
}

data class Autocollant(val emoji: String, val x: Float, val y: Float, val taille: Float = 0.16f, val angle: Float = 0f, val image: String? = null)

data class Decor(
    val fond: String = "uni", val couleur1: String = "#FFFFFF", val couleur2: String = "#F4B6C2", val forme: String = "rectangle",
    val texte: String = "", val sousTexte: String = "", val couleurTexte: String = "#222222", val police: String = "elegante", val marge: Boolean = false,
    val autocollants: List<Autocollant> = emptyList(), val photoL: Float = 1f, val photoH: Float = 1f, val photoX: Float = 0f, val photoY: Float = 0f,
    val photoE: Float = 1f, val photoPos: List<Pair<Float, Float>> = emptyList(), val texteX: Float = 0f, val texteY: Float = 0f,
    val imageZoom: Float = 1f, val imageX: Float = 0.5f, val imageY: Float = 0.5f, val imageVoile: Float = 0f,
) {
    fun json() = JSONObject().apply {
        put("fond", fond); put("couleur1", couleur1); put("couleur2", couleur2); put("forme", forme); put("texte", texte); put("sous_texte", sousTexte)
        put("couleur_texte", couleurTexte); put("police", police); put("marge", marge)
        put("autocollants", JSONArray(autocollants.map { a -> JSONObject().apply { put("emoji", a.emoji); put("x", a.x.toDouble()); put("y", a.y.toDouble()); put("taille", a.taille.toDouble()); put("angle", a.angle.toDouble()); a.image?.let { put("image", it) } } }))
        for ((k, v) in listOf("photo_l" to photoL, "photo_h" to photoH, "photo_x" to photoX, "photo_y" to photoY, "photo_e" to photoE, "texte_x" to texteX, "texte_y" to texteY,
            "image_zoom" to imageZoom, "image_x" to imageX, "image_y" to imageY, "image_voile" to imageVoile)) put(k, v.toDouble())
        put("photo_pos", JSONArray(photoPos.map { JSONObject().put("x", it.first.toDouble()).put("y", it.second.toDouble()) }))
    }

    companion object {
        fun de(j: JSONObject?): Decor {
            if (j == null) return Decor()
            fun n(k: String, d: Float) = j.optDouble(k, d.toDouble()).toFloat()
            fun t(k: String, d: String) = j.optString(k, d).ifEmpty { d }
            return Decor(t("fond", "uni"), t("couleur1", "#FFFFFF"), t("couleur2", "#F4B6C2"), t("forme", "rectangle"), j.optString("texte"), j.optString("sous_texte"),
                t("couleur_texte", "#222222"), t("police", "elegante"), j.optBoolean("marge"),
                j.optJSONArray("autocollants").objets().map { a -> Autocollant(a.optString("emoji"), a.optDouble("x", 0.5).toFloat(), a.optDouble("y", 0.5).toFloat(), a.optDouble("taille", 0.16).toFloat(), a.optDouble("angle", 0.0).toFloat(), a.optString("image").ifEmpty { null }) },
                n("photo_l", 1f).coerceIn(0.3f, 1f), n("photo_h", 1f).coerceIn(0.3f, 1f), n("photo_x", 0f), n("photo_y", 0f), maxOf(0f, n("photo_e", 1f)),
                j.optJSONArray("photo_pos").objets().map { it.optDouble("x", 0.0).toFloat() to it.optDouble("y", 0.0).toFloat() }, n("texte_x", 0f), n("texte_y", 0f),
                maxOf(1f, n("image_zoom", 1f)), n("image_x", 0.5f), n("image_y", 0.5f), n("image_voile", 0f))
        }

        private fun coins(a: String, b: String) = listOf(Autocollant(a, 0.09f, 0.05f, angle = -15f), Autocollant(b, 0.91f, 0.05f, angle = 15f), Autocollant(b, 0.08f, 0.8f, angle = 12f), Autocollant(a, 0.92f, 0.8f, angle = -12f))
        val modeles = listOf(
            "Blanc" to Decor("uni", "#FFFFFF", "#FFFFFF", marge = true),
            "Noir et or" to Decor("uni", "#141414", "#C9A24B", couleurTexte = "#D9B65C", marge = true),
            "Vichy rose" to Decor("vichy", "#FFF7F9", "#F08CA6", "arrondi", couleurTexte = "#8C2F4B", marge = true),
            "Rayures bleues" to Decor("rayures", "#F5FAFF", "#A9CBE8", "ovale", couleurTexte = "#234A6B", marge = true),
            "Champagne" to Decor("degrade", "#FBF4E6", "#E2C99A", "arrondi", couleurTexte = "#6B4E1F", police = "manuscrite", marge = true),
            "Tropical" to Decor("degrade", "#0F6B5C", "#F2A541", "arrondi", couleurTexte = "#FFFFFF", police = "moderne", marge = true, autocollants = coins("🌴", "🌺")),
            "Confettis" to Decor("confettis", "#FFFFFF", "#E4405F", "arrondi", couleurTexte = "#222222", police = "moderne", marge = true),
            "Cœurs" to Decor("pois", "#FFF1F3", "#F7C6D0", "ovale", couleurTexte = "#B3224A", police = "manuscrite", marge = true, autocollants = coins("❤️", "💍")),
            "Nwèl" to Decor("rayures", "#A3182B", "#8A1022", "arrondi", couleurTexte = "#FFFFFF", police = "manuscrite", marge = true, autocollants = coins("🎄", "⭐️")),
        )
    }
}

data class Question(val id: String = UUID.randomUUID().toString(), val texte: String = "", val genre: String = "texte", val choix: List<String> = emptyList(), val obligatoire: Boolean = false) {
    val valable get() = texte.isNotBlank() && (genre != "choix" || choix.size >= 2)
    fun accepte(r: String): Boolean {
        val t = r.trim()
        if (t.isEmpty()) return !obligatoire
        return when (genre) { "mail" -> Regex("[^\\s@]+@[^\\s@]+\\.[^\\s@]{2,}").matches(t); "telephone" -> t.count(Char::isDigit) >= 9; else -> true }
    }
    fun json() = JSONObject().put("id", id).put("texte", texte).put("genre", genre).put("choix", JSONArray(choix)).put("obligatoire", obligatoire)

    companion object {
        val genres = listOf("texte" to "Texte libre", "choix" to "Choix dans une liste", "note" to "Note de 1 à 5", "mail" to "Adresse mail", "telephone" to "Téléphone")
        fun de(j: JSONObject) = Question(j.optString("id").ifEmpty { UUID.randomUUID().toString() }, j.optString("texte"), j.optString("genre", "texte"),
            j.optJSONArray("choix")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList(), j.optBoolean("obligatoire"))
    }
}

fun JSONArray?.objets(): List<JSONObject> = this?.let { a -> (0 until a.length()).mapNotNull { a.optJSONObject(it) } } ?: emptyList()
fun JSONObject.texteOuNul(k: String): String? = if (isNull(k)) null else optString(k).ifEmpty { null }

/** Tout ce qui décide du résultat d'une photo. */
data class Style(val format: Format = Format.ECRAN, val decor: Decor = Decor(), val filtre: String = "original", val fondDerriere: String = "", val couleurDerriere: String = "#F4E3D7",
                 val imageDerriere: File? = null, val beaute: Int = 0, val fondPhoto: File? = null)

/** Un événement : son dossier et son fichier evenement.json, identique à celui de l'iPhone (les réglages inconnus ici sont gardés). */
class Evenement(val dossier: File, val j: JSONObject) {
    val ref: String get() = j.optString("reference")
    val nom: String get() = j.optString("nom", "Événement")
    val date: String get() = j.optString("date")
    val forfait: Int get() = j.optInt("forfait_photos", 0)
    /** Secondes laissées aux invités avant la prise, et message « Préparez-vous ! » avant le décompte. */
    val decompte: Int get() = (j.optJSONObject("capture")?.optDouble("compte_a_rebours_s", 5.0) ?: 5.0).toInt().coerceIn(1, 30)
    val annonce: Boolean get() = j.optJSONObject("capture")?.optBoolean("annonce", true) ?: true
    val questions: List<Question> get() = j.optJSONArray("questions").objets().map(Question::de)
    val sorties: File get() = File(dossier, "sorties").apply { mkdirs() }
    val style: Style get() = Style(Format.de(j.texteOuNul("format_photo")), Decor.de(j.optJSONObject("decor_photo")), j.texteOuNul("filtre_photo") ?: "original",
        j.texteOuNul("fond_derriere") ?: "", j.texteOuNul("fond_derriere_couleur") ?: "#F4E3D7", File(dossier, FOND_DERRIERE).takeIf { it.exists() }, j.optInt("beaute", 0).coerceIn(0, 3),
        File(dossier, "fond-photo.jpg").takeIf { it.exists() })
    /** Photos seules : ce sont elles qui comptent dans le nombre prévu. */
    val photos: List<File> get() = fichiers.filter { it.name.endsWith("-photo.jpg") }
    val fichiers: List<File> get() = sorties.listFiles { f -> TYPES.keys.any { f.name.endsWith("-${finNom(it)}") } }?.sortedByDescending { it.name } ?: emptyList()
    /** Ce que les invités peuvent faire ici (la vidéo 360 demande une GoPro : iPhone seulement). */
    val types: List<String> get() = (j.optJSONArray("types")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: listOf("photo")).filter { it in TYPES && Compte.permis(it) }
    val lienGalerie: String get() = "${BuildConfig.SERVEUR}/g/$ref"

    fun nouveauFichier(type: String): File = File(sorties, String.format(Locale.US, "%03d-%s-${finNom(type)}", numeroSuivant(), SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())))
    private fun numeroSuivant() = (fichiers + (File(dossier, "retirees").listFiles()?.toList() ?: emptyList())).mapNotNull { it.name.take(3).toIntOrNull() }.maxOrNull()?.plus(1) ?: 1

    companion object {
        const val FOND_DERRIERE = "fond-derriere.jpg"
        val TYPES = linkedMapOf("photo" to "Photo", "boomerang" to "Boomerang", "gif" to "GIF")
        fun finNom(t: String) = when (t) { "boomerang" -> "boomerang.mp4"; "gif" -> "gif.gif"; else -> "photo.jpg" }
        fun mime(f: File) = when (f.extension) { "mp4" -> "video/mp4"; "gif" -> "image/gif"; else -> "image/jpeg" }
    }
}
