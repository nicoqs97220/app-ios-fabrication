package fr.fwi360.monphotobooth

import android.graphics.*
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min

/** Fond retiré derrière les invités et peau lissée, sur l'appareil. À appeler hors de l'écran (calcul long). */
object Retouche {
    val fonds = listOf("" to "Vrai décor", "flou" to "Flou", "couleur" to "Couleur", "image" to "Image")
    val niveaux = listOf("Sans", "Léger", "Moyen", "Fort")
    private val decoupe by lazy { Segmentation.getClient(SelfieSegmenterOptions.Builder().setDetectorMode(SelfieSegmenterOptions.SINGLE_IMAGE_MODE).build()) }
    private val visages by lazy { FaceDetection.getClient(FaceDetectorOptions.Builder().setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE).build()) }

    fun photo(i: Bitmap, st: Style): Pair<Bitmap, String?> {
        var b = if (i.config == Bitmap.Config.ARGB_8888) i else i.copy(Bitmap.Config.ARGB_8888, false)
        val origine = b
        if (st.beaute > 0) b = try { lisser(b, floatArrayOf(0f, 0.35f, 0.6f, 0.85f)[st.beaute.coerceIn(0, 3)]) } catch (e: Exception) { b }
        if (st.fondDerriere.isEmpty()) return b to null
        if (st.fondDerriere == "image" && st.imageDerriere?.exists() != true) return b to "L'image de fond manque : la photo garde son vrai décor."
        return try { changerFond(b, origine, st) } catch (e: Exception) { b to "Le fond n'a pas pu être retiré sur cette photo : elle garde son vrai décor." }
    }

    private fun changerFond(b: Bitmap, origine: Bitmap, st: Style): Pair<Bitmap, String?> {
        val m = Tasks.await(decoupe.process(InputImage.fromBitmap(origine, 0)), 30, TimeUnit.SECONDS)
        val n = m.width * m.height; val p = IntArray(n); var somme = 0.0
        m.buffer.rewind()
        for (k in 0 until n) {
            // Bord resserré : ni halo du vrai décor, ni coupe nette.
            val v = ((m.buffer.float - 0.35f) / 0.4f).coerceIn(0f, 1f); somme += v; p[k] = (v * 255).toInt() shl 24
        }
        garderLesInvites(p, m.width, m.height)
        // Sécurité, comme sur iPhone : si un visage reconnu disparaît avec le décor, le détourage est faux et la photo reste entière.
        val v = try { Tasks.await(visages.process(InputImage.fromBitmap(origine, 0)), 30, TimeUnit.SECONDS).map { it.boundingBox } } catch (e: Exception) { emptyList() }
        val haut = v.maxOfOrNull { it.height() } ?: 0; val kx = m.width.toFloat() / b.width; val ky = m.height.toFloat() / b.height
        for (r in v) if (r.height() >= haut * 0.6f) {
            var t = 0L; var q = 0
            for (y in ((r.top + r.height() * 0.2f) * ky).toInt().coerceAtLeast(0) until ((r.bottom - r.height() * 0.2f) * ky).toInt().coerceAtMost(m.height))
                for (x in ((r.left + r.width() * 0.2f) * kx).toInt().coerceAtLeast(0) until ((r.right - r.width() * 0.2f) * kx).toInt().coerceAtMost(m.width)) { t += p[y * m.width + x] ushr 24; q++ }
            if (q > 0 && t / q < 153) return b to "Le fond n'a pas pu être retiré sur cette photo : elle garde son vrai décor."
        }
        if (somme / n < 0.01) return b to "Personne n'a été reconnu sur cette photo : elle garde son vrai décor."
        val masque = Bitmap.createBitmap(p, m.width, m.height, Bitmap.Config.ARGB_8888)
        val z = RectF(0f, 0f, b.width.toFloat(), b.height.toFloat()); val lisse = Paint(Paint.FILTER_BITMAP_FLAG)
        val gens = Bitmap.createBitmap(b.width, b.height, Bitmap.Config.ARGB_8888)
        Canvas(gens).apply { drawBitmap(b, 0f, 0f, null); drawBitmap(masque, null, z, Paint(Paint.FILTER_BITMAP_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN) }) }
        val o = Bitmap.createBitmap(b.width, b.height, Bitmap.Config.ARGB_8888); val c = Canvas(o)
        when (st.fondDerriere) {
            "couleur" -> c.drawColor(Dessin.couleur(st.couleurDerriere))
            "image" -> Dessin.remplir(c, Dessin.lire(st.imageDerriere!!.readBytes()) ?: return b to "L'image de fond est illisible.", z, lisse)
            else -> {
                val pl = max(1, b.width / 6); val ph = max(1, b.height / 6)
                val petit = Bitmap.createScaledBitmap(b, pl, ph, true); val q = IntArray(pl * ph)
                petit.getPixels(q, 0, pl, 0, 0, pl, ph); flouter(q, pl, ph, max(2, max(pl, ph) / 50))
                c.drawBitmap(Bitmap.createBitmap(q, pl, ph, Bitmap.Config.ARGB_8888), null, z, lisse)
            }
        }
        c.drawBitmap(gens, 0f, 0f, null)
        return o to null
    }

    /** Enlève les morceaux de décor pris pour des personnes : seuls restent les grands ensembles et leurs bords. */
    private fun garderLesInvites(p: IntArray, w: Int, h: Int) {
        val n = p.size; val groupe = IntArray(n); val file = IntArray(n); val tailles = ArrayList<Int>().apply { add(0) }
        for (d in 0 until n) {
            if (groupe[d] != 0 || p[d] ushr 24 < 200) continue
            val g = tailles.size; var a = 0; var z = 1; file[0] = d; groupe[d] = g
            fun voir(k: Int) { if (groupe[k] == 0 && p[k] ushr 24 >= 200) { groupe[k] = g; file[z++] = k } }
            while (a < z) { val k = file[a++]; val x = k % w; if (x > 0) voir(k - 1); if (x < w - 1) voir(k + 1); if (k >= w) voir(k - w); if (k < n - w) voir(k + w) }
            tailles += z
        }
        val mini = tailles.max() * 15 / 100; val loin = max(3, max(w, h) / 80)
        // Depuis les ensembles gardés, on reprend le bord doux (cheveux, doigts) sur une petite distance.
        val dist = IntArray(n) { -1 }; var a = 0; var z = 0
        for (k in 0 until n) if (groupe[k] != 0 && tailles[groupe[k]] >= mini) { dist[k] = 0; file[z++] = k }
        while (a < z) {
            val k = file[a++]; if (dist[k] >= loin) continue; val x = k % w
            fun voir(q: Int) { if (dist[q] < 0 && p[q] != 0) { dist[q] = dist[k] + 1; file[z++] = q } }
            if (x > 0) voir(k - 1); if (x < w - 1) voir(k + 1); if (k >= w) voir(k - w); if (k < n - w) voir(k + w)
        }
        for (k in 0 until n) if (dist[k] < 0) p[k] = 0
    }

    /** Lisse la peau des visages sans l'éclaircir ; yeux, bouche, cheveux et bijoux restent nets. */
    private fun lisser(b: Bitmap, force: Float): Bitmap {
        val l = Tasks.await(visages.process(InputImage.fromBitmap(b, 0)), 30, TimeUnit.SECONDS).map { it.boundingBox }.filter { it.height() > 24 }
        if (l.isEmpty()) return b
        val o = b.copy(Bitmap.Config.ARGB_8888, true)
        for (f in l) {
            val dx = f.width() * 12 / 100; val dy = f.height() * 20 / 100
            val x0 = max(0, f.left - dx); val y0 = max(0, f.top - dy); val w = min(b.width, f.right + dx) - x0; val h = min(b.height, f.bottom + dy) - y0
            if (w < 8 || h < 8) continue
            val net = IntArray(w * h); o.getPixels(net, 0, w, x0, y0, w, h)
            val doux = net.copyOf(); val rayon = max(1, (f.height() * 0.022f).toInt()); flouter(doux, w, h, rayon)
            val detail = IntArray(w * h) { k ->
                val a = net[k]; val d = doux[k]
                val e = max(max(kotlin.math.abs((a shr 16 and 255) - (d shr 16 and 255)), kotlin.math.abs((a shr 8 and 255) - (d shr 8 and 255))), kotlin.math.abs((a and 255) - (d and 255)))
                (e * 7 - 76).coerceIn(0, 255)
            }
            flouter(detail, w, h, max(1, rayon / 3))
            val cx = w / 2f; val cy = h / 2f; val rx = w / 2f; val ry = h / 2f
            for (k in net.indices) {
                val ux = (k % w - cx) / rx; val uy = (k / w - cy) / ry; val r = kotlin.math.sqrt(ux * ux + uy * uy)
                val m = ((1f - r) / 0.15f).coerceIn(0f, 1f) * (1f - (detail[k] and 255) / 255f) * force * 0.8f
                if (m <= 0f) continue
                val a = net[k]; val d = doux[k]
                fun mel(s: Int) = ((a shr s and 255) + ((d shr s and 255) - (a shr s and 255)) * m).toInt().coerceIn(0, 255)
                net[k] = (255 shl 24) or (mel(16) shl 16) or (mel(8) shl 8) or mel(0)
            }
            o.setPixels(net, 0, w, x0, y0, w, h)
        }
        return o
    }

    /** Flou doux : trois moyennes glissantes dans chaque sens. */
    fun flouter(p: IntArray, w: Int, h: Int, r: Int) {
        val ligne = IntArray(max(w, h))
        fun passe(debut: Int, pas: Int, n: Int) {
            var sr = 0; var sv = 0; var sb = 0; val t = 2 * r + 1
            fun lu(i: Int) = p[debut + i.coerceIn(0, n - 1) * pas]
            for (i in -r..r) { val c = lu(i); sr += c shr 16 and 255; sv += c shr 8 and 255; sb += c and 255 }
            for (i in 0 until n) {
                ligne[i] = (255 shl 24) or (sr / t shl 16) or (sv / t shl 8) or (sb / t)
                val a = lu(i - r); val c = lu(i + r + 1)
                sr += (c shr 16 and 255) - (a shr 16 and 255); sv += (c shr 8 and 255) - (a shr 8 and 255); sb += (c and 255) - (a and 255)
            }
            for (i in 0 until n) p[debut + i * pas] = ligne[i]
        }
        repeat(3) { for (y in 0 until h) passe(y * w, 1, w); for (x in 0 until w) passe(x, w, h) }
    }
}
