package fr.fwi360.monphotobooth

import android.graphics.*
import android.util.Base64
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayInputStream
import java.io.File
import kotlin.math.max
import kotlin.math.min

/** Dessine la feuille finie : décor, photos recadrées au centre, texte, autocollants. Mêmes mesures que sur iPhone. */
object Dessin {
    fun couleur(s: String): Int = try { Color.parseColor(s) } catch (e: Exception) { Color.WHITE }

    /** Lit une photo redressée, pas plus grande que nécessaire. */
    fun lire(d: ByteArray, cote: Int = 2200): Bitmap? {
        val b = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(d, 0, d.size, b)
        if (b.outWidth <= 0) return null
        var e = 1
        while (max(b.outWidth, b.outHeight) / (e * 2) >= cote) e *= 2
        val i = BitmapFactory.decodeByteArray(d, 0, d.size, BitmapFactory.Options().apply { inSampleSize = e }) ?: return null
        val sens = try { ExifInterface(ByteArrayInputStream(d)).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1) } catch (x: Exception) { 1 }
        val m = Matrix()
        when (sens) {
            2 -> m.postScale(-1f, 1f); 3 -> m.postRotate(180f); 4 -> m.postScale(1f, -1f)
            5 -> { m.postRotate(90f); m.postScale(-1f, 1f) }; 6 -> m.postRotate(90f)
            7 -> { m.postRotate(270f); m.postScale(-1f, 1f) }; 8 -> m.postRotate(270f)
        }
        return if (m.isIdentity) i else Bitmap.createBitmap(i, 0, 0, i.width, i.height, m, true)
    }

    fun remplir(c: Canvas, i: Bitmap, z: RectF, p: Paint, zoom: Float = 1f, px: Float = 0.5f, py: Float = 0.5f) {
        val e = max(z.width() / i.width, z.height() / i.height) * zoom; val w = i.width * e; val h = i.height * e
        val x = z.left + (z.width() - w) * px; val y = z.top + (z.height() - h) * py
        c.save(); c.clipRect(z); c.drawBitmap(i, null, RectF(x, y, x + w, y + h), p); c.restore()
    }

    fun feuille(st: Style, echelle: Float = 1f, photo: (Int, RectF) -> Bitmap?): Bitmap {
        val f = st.format; val d = st.decor; val L = f.l.toFloat(); val H = f.h.toFloat()
        val b = Bitmap.createBitmap(max(1, (L * echelle).toInt()), max(1, (H * echelle).toInt()), Bitmap.Config.ARGB_8888)
        val c = Canvas(b); c.scale(echelle, echelle)
        fond(c, d, L, H)
        if (d.fond == "image") st.fondPhoto?.let { lire(it.readBytes()) }?.let {
            remplir(c, it, RectF(0f, 0f, L, H), Paint(Paint.FILTER_BITMAP_FLAG), d.imageZoom, d.imageX, d.imageY)
            if (d.imageVoile > 0) c.drawColor(Color.argb((min(0.9f, d.imageVoile) * 255).toInt(), 255, 255, 255))
        }
        val zones = f.emplacements(d); val plein = zones.size == 1 && !d.marge
        zones.forEachIndexed { i, z ->
            val p = photo(i, z) ?: return@forEachIndexed
            c.save()
            val chemin = Path()
            when { plein || d.forme == "rectangle" -> chemin.addRect(z, Path.Direction.CW)
                d.forme == "arrondi" -> { val r = min(z.width(), z.height()) * 0.09f; chemin.addRoundRect(z, r, r, Path.Direction.CW) }
                else -> chemin.addOval(z, Path.Direction.CW) }
            // Découpe adoucie sur les bords (clipPath seul laisse des escaliers).
            val peinture = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            val e = max(z.width() / p.width, z.height() / p.height)
            peinture.shader = BitmapShader(p, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                setLocalMatrix(Matrix().apply { setScale(e, e); postTranslate(z.centerX() - p.width * e / 2, z.centerY() - p.height * e / 2) })
            }
            c.drawPath(chemin, peinture)
            c.restore()
        }
        texte(c, d, f, L, H, plein)
        for (a in d.autocollants) autocollant(c, a, L, H)
        return b
    }

    private fun fond(c: Canvas, d: Decor, L: Float, H: Float) {
        val c1 = couleur(d.couleur1); val c2 = couleur(d.couleur2)
        c.drawColor(c1)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = c2 }
        when (d.fond) {
            "rayures" -> { p.strokeWidth = 22f; var x = -H; while (x < L + 60) { c.drawLine(x, H + 30, x + H + 60, -30f, p); x += 62 } }
            "pois" -> { var y = 0f; var n = 0; while (y < H + 40) { var x = if (n % 2 == 0) 0f else 40f; while (x < L + 40) { c.drawCircle(x, y, 11f, p); x += 80 }; y += 40; n++ } }
            "vichy" -> { p.alpha = 115; var x = 0f; while (x < L) { c.drawRect(x, 0f, x + 40, H, p); x += 80 }; var y = 0f; while (y < H) { c.drawRect(0f, y, L, y + 40, p); y += 80 } }
            "confettis" -> {
                var g = 360L
                fun hasard(): Float { g = (g * 1103515245L + 12345L) and 0x7fffffffL; return (g shr 8).toFloat() / 0x7fffff }
                val pal = intArrayOf(c2, couleur("#F2B705"), couleur("#2A9D8F"), couleur("#3A86FF"))
                for (i in 0 until (L * H / 5200).toInt()) {
                    val x = hasard() * L; val y = hasard() * H; val a = hasard() * 180
                    c.save(); c.translate(x, y); c.rotate(a); p.color = pal[i % 4]; c.drawRect(-11f, -5f, 11f, 5f, p); c.restore()
                }
            }
            "degrade" -> { p.shader = LinearGradient(0f, 0f, 0f, H, c1, c2, Shader.TileMode.CLAMP); c.drawRect(0f, 0f, L, H, p) }
        }
    }

    fun police(s: String): Typeface = when (s) {
        "moderne" -> Typeface.create("sans-serif-medium", Typeface.BOLD)
        "manuscrite" -> Typeface.create("cursive", Typeface.BOLD)
        else -> Typeface.create("serif", Typeface.NORMAL)
    }

    private fun texte(c: Canvas, d: Decor, f: Format, L: Float, H: Float, surPhoto: Boolean) {
        val t = d.texte.trim(); val s = d.sousTexte.trim()
        if (t.isEmpty() && s.isEmpty()) return
        val bande = f.bandeTexte(surPhoto)
        val h1 = min(bande.height() * (if (s.isEmpty()) 0.5f else 0.4f), L * 0.16f)
        fun ligne(x: String, m: Float): Triple<String, Paint, Float> {
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = police(d.police); color = couleur(d.couleurTexte); textAlign = Paint.Align.CENTER; if (surPhoto) setShadowLayer(10f, 0f, 0f, 0x99000000.toInt()) }
            var k = m
            while (true) { p.textSize = k; if (p.measureText(x) <= bande.width() || k <= 16) break; k *= 0.94f }
            return Triple(x, p, p.fontMetrics.descent - p.fontMetrics.ascent)
        }
        val l = listOfNotNull(t.takeIf { it.isNotEmpty() }?.let { ligne(it, h1) }, s.takeIf { it.isNotEmpty() }?.let { ligne(it, h1 * 0.5f) })
        val tot = l.map { it.third }.sum(); val larg = l.maxOf { it.second.measureText(it.first) }
        val cx = min(max(larg / 2, L - larg / 2), max(larg / 2, L / 2 + d.texteX * L))
        var y = min(max(0f, H - tot), max(0f, bande.centerY() + d.texteY * H - tot / 2))
        for ((x, p, h) in l) { c.drawText(x, cx, y - p.fontMetrics.ascent, p); y += h }
    }

    private fun autocollant(c: Canvas, a: Autocollant, L: Float, H: Float) {
        c.save(); c.translate(L * a.x, H * a.y); c.rotate(a.angle)
        val i = a.image?.let { try { val o = Base64.decode(it, Base64.DEFAULT); BitmapFactory.decodeByteArray(o, 0, o.size) } catch (e: Exception) { null } }
        if (i != null) { val l = L * a.taille; val h = l * i.height / i.width; c.drawBitmap(i, null, RectF(-l / 2, -h / 2, l / 2, h / 2), Paint(Paint.FILTER_BITMAP_FLAG)) }
        else if (a.emoji.isNotEmpty()) { val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = L * a.taille; textAlign = Paint.Align.CENTER }; c.drawText(a.emoji, 0f, -(p.fontMetrics.ascent + p.fontMetrics.descent) / 2, p) }
        c.restore()
    }

    val filtres = listOf("original" to "Original", "noirblanc" to "Noir et blanc", "film" to "Film", "vintage" to "Vintage", "vif" to "Vif", "chaud" to "Chaud")

    fun matrice(f: String): ColorMatrix? {
        fun contraste(k: Float) = ColorMatrix(floatArrayOf(k, 0f, 0f, 0f, 127.5f * (1 - k), 0f, k, 0f, 0f, 127.5f * (1 - k), 0f, 0f, k, 0f, 127.5f * (1 - k), 0f, 0f, 0f, 1f, 0f))
        return when (f) {
            "noirblanc" -> ColorMatrix().apply { setSaturation(0f); postConcat(contraste(1.06f)) }
            "film" -> ColorMatrix().apply { setSaturation(0.85f); postConcat(contraste(1.12f)) }
            "vintage" -> ColorMatrix(floatArrayOf(0.79f, 0.27f, 0.07f, 0f, 0f, 0.12f, 0.89f, 0.06f, 0f, 0f, 0.1f, 0.19f, 0.7f, 0f, 0f, 0f, 0f, 0f, 1f, 0f))
            "vif" -> ColorMatrix().apply { setSaturation(1.3f); postConcat(contraste(1.07f)) }
            "chaud" -> ColorMatrix(floatArrayOf(1.05f, 0f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 0f, 0.9f, 0f, 0f, 0f, 0f, 0f, 1f, 0f))
            else -> null
        }
    }

    fun filtrer(i: Bitmap, f: String): Bitmap {
        val m = matrice(f) ?: return i
        val o = Bitmap.createBitmap(i.width, i.height, Bitmap.Config.ARGB_8888)
        val c = Canvas(o); c.drawBitmap(i, 0f, 0f, Paint().apply { colorFilter = ColorMatrixColorFilter(m) })
        if (f == "vintage") {
            val r = max(i.width, i.height) * 0.75f
            c.drawRect(0f, 0f, i.width.toFloat(), i.height.toFloat(), Paint().apply { shader = RadialGradient(i.width / 2f, i.height / 2f, r, intArrayOf(0, 0, 0x88000000.toInt()), floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP) })
        }
        return o
    }

    /** Invités dessinés, pour l'aperçu sans vraie photo. */
    fun exemple(i: Int, z: RectF, st: Style): Bitmap {
        val w = z.width().toInt().coerceAtLeast(1); val h = z.height().toInt().coerceAtLeast(1)
        val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888); val c = Canvas(b); val p = Paint(Paint.ANTI_ALIAS_FLAG)
        val murs = listOf("#CFE3EA", "#F1DDC9", "#DCD3EA", "#D5E6D0"); val habits = listOf("#C8553D", "#2F6F7E", "#E0A030", "#7A4E8A"); val peaux = listOf("#5B3A29", "#8A5A3C", "#6E4530", "#A5714E")
        c.drawColor(couleur(if (st.fondDerriere == "couleur") st.couleurDerriere else murs[i % 4]))
        if (st.fondDerriere == "image") st.imageDerriere?.takeIf { it.exists() }?.let { lire(it.readBytes(), 900) }?.let { remplir(c, it, RectF(0f, 0f, w.toFloat(), h.toFloat()), Paint(Paint.FILTER_BITMAP_FLAG)) }
        val u = min(w, h).toFloat()
        (if (i % 2 == 0) listOf(-0.2f, 0.2f) else listOf(0f)).forEachIndexed { k, dx ->
            val x = w / 2f + dx * u; val y = h / 2f - u * 0.06f + k * u * 0.05f
            p.style = Paint.Style.FILL
            p.color = couleur(habits[(i + k) % 4]); c.drawRoundRect(RectF(x - u * 0.24f, y + u * 0.17f, x + u * 0.24f, y + h), u * 0.16f, u * 0.16f, p)
            p.color = couleur("#1E1512"); c.drawOval(RectF(x - u * 0.17f, y - u * 0.2f, x + u * 0.17f, y + u * 0.14f), p)
            p.color = couleur(peaux[(i + k) % 4]); c.drawOval(RectF(x - u * 0.125f, y - u * 0.13f, x + u * 0.125f, y + u * 0.18f), p)
            p.style = Paint.Style.STROKE; p.color = Color.WHITE; p.strokeWidth = max(1f, u * 0.016f)
            c.drawArc(RectF(x - u * 0.055f, y - u * 0.005f, x + u * 0.055f, y + u * 0.105f), 17f, 146f, false, p)
        }
        return b
    }

    /** Photo finie, écrite en JPEG. Renvoie les remarques (fond non retiré, par exemple). */
    fun composer(photos: List<ByteArray>, st: Style, vers: File): List<String> {
        val remarques = mutableListOf<String>()
        val i = feuille(st) { n, z ->
            val brute = photos.getOrNull(n)?.let { lire(it, max(z.width(), z.height()).toInt()) } ?: throw IllegalStateException("Photo ${n + 1} illisible.")
            val (r, m) = Retouche.photo(brute, st)
            m?.let { if (it !in remarques) remarques.add(it) }
            filtrer(r, st.filtre)
        }
        val temp = File(vers.path + ".partiel")
        temp.outputStream().use { check(i.compress(Bitmap.CompressFormat.JPEG, 90, it)) { "Enregistrement de la photo impossible." } }
        check(temp.renameTo(vers)) { "Enregistrement de la photo impossible." }
        return remarques
    }
}
