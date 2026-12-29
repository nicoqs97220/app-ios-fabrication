package fr.fwi360.monphotobooth

import android.content.Context
import android.graphics.*
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.hypot
import kotlin.random.Random

/**
 * Version démo : la photo sort en petite taille, couverte du logo 360 FWI. Le détail n'existe pas dans le fichier,
 * aucun outil ne peut donc retrouver la vraie photo. Rien n'est gardé ni mis dans la galerie.
 */
object Demo {
    const val TEXTE = "DÉMO · 360 FWI"
    const val MAX = 20

    /** Logos en travers, à une place et un angle différents à chaque fois, sur fond transparent. */
    fun marque(c: Context, w: Int, h: Int): Bitmap {
        val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888); val t = Canvas(b)
        val logo = BitmapFactory.decodeResource(c.resources, R.drawable.logo360); val pas = minOf(w, h) * 0.42f
        val p = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply { alpha = 153 }
        val e = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(204, 255, 255, 255); textSize = pas * 0.13f; typeface = Typeface.DEFAULT_BOLD; setShadowLayer(3f, 0f, 0f, Color.argb(150, 0, 0, 0)) }
        t.save(); t.translate(w / 2f, h / 2f); t.rotate(-22f - Random.nextFloat() * 13f)
        val d = hypot(w.toFloat(), h.toFloat()) / 2 + pas; val dx = Random.nextFloat() * pas; var y = -d + Random.nextFloat() * pas; var ligne = 0
        while (y < d) {
            var x = -d + dx + if (ligne % 2 == 0) 0f else pas / 2
            while (x < d) {
                t.drawBitmap(logo, null, RectF(x, y, x + pas * 0.72f, y + pas * 0.72f * logo.height / logo.width), p)
                t.drawText(TEXTE, x - pas * 0.1f, y + pas * 0.72f, e); x += pas
            }
            y += pas * 0.86f; ligne++
        }
        t.restore()
        // Bandeau plein au milieu : il passe sur les visages.
        val bh = h * 0.075f; val by = h * (0.36f + Random.nextFloat() * 0.14f)
        t.drawRect(0f, by, w.toFloat(), by + bh, Paint().apply { color = Color.argb(140, 0, 0, 0) })
        val g = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = minOf(bh * 0.6f, w * 0.09f); typeface = Typeface.DEFAULT_BOLD; textAlign = Paint.Align.CENTER }
        t.drawText(TEXTE, w / 2f, by + bh / 2 - (g.ascent() + g.descent()) / 2, g)
        return b
    }

    fun poser(b: Bitmap, m: Bitmap): Bitmap = b.copy(Bitmap.Config.ARGB_8888, true).also { Canvas(it).drawBitmap(m, null, Rect(0, 0, it.width, it.height), Paint(Paint.FILTER_BITMAP_FLAG)) }

    /** Remplace la photo par sa version démo : 480 points sur le grand côté. */
    fun photo(c: Context, f: File) {
        val b = checkNotNull(Dessin.lire(f.readBytes(), 1000)) { "Photo de démo illisible." }; val e = minOf(1f, 480f / maxOf(b.width, b.height))
        val p = Bitmap.createScaledBitmap(b, (b.width * e).toInt(), (b.height * e).toInt(), true)
        f.outputStream().use { poser(p, marque(c, p.width, p.height)).compress(Bitmap.CompressFormat.JPEG, 60, it) }
    }

    /** Image fixe envoyée pour le QR code de démo. */
    fun image(f: File): ByteArray? = lireVignette(f, 640)?.let { b -> ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, 60, it) }.toByteArray() }
    fun fichier(c: Context, type: String) = File(c.cacheDir, "demo-${System.nanoTime()}." + when (type) { "boomerang" -> "mp4"; "gif" -> "gif"; else -> "jpg" })
    fun effacer(f: File) { f.delete(); petiteImage(f).delete() }
}
