package fr.fwi360.monphotobooth

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.media.*
import java.io.File
import java.io.OutputStream

/** GIF et boomerang à partir d'une rafale d'images, avec le cadre et le texte de l'événement. */
object Animation {
    const val IMAGES = 24
    const val BOOMERANG = 5.0   // secondes filmées
    const val PAS = 100L   // millisecondes entre deux images de la rafale

    /** Images habillées en 9:16. `miroir` : l'aperçu de l'appareil avant est retourné, on le remet à l'endroit. */
    fun habiller(l: List<Bitmap>, st: Style, large: Int, miroir: Boolean): List<Bitmap> {
        val s = st.copy(format = Format.ECRAN, decor = st.decor.copy(marge = false, photoPos = emptyList()))
        return l.map { b ->
            val i = if (miroir) Bitmap.createBitmap(b, 0, 0, b.width, b.height, Matrix().apply { postScale(-1f, 1f) }, true) else b
            val f = Dessin.filtrer(i, st.filtre)
            Dessin.feuille(s, large / 1080f) { _, _ -> f }
        }
    }

    /** Aller puis retour, comme sur iPhone. */
    fun <T> allerRetour(l: List<T>): List<T> = l + l.drop(1).dropLast(1).reversed()

    /** Boomerang : aller puis retour, à la vitesse filmée. Les images restent compressées en mémoire, une seule est ouverte à la fois. */
    fun boomerang(rafale: List<ByteArray>, secondes: Double, st: Style, large: Int, miroir: Boolean, dessus: Bitmap?, vers: File) {
        val l = rafale.map { d ->
            val b = habiller(listOf(BitmapFactory.decodeByteArray(d, 0, d.size)), st, large, miroir)[0].let { if (dessus == null) it else Demo.poser(it, dessus) }
            java.io.ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, 92, it) }.toByteArray()
        }
        petiteImage(vers).writeBytes(l[0]); val ordre = allerRetour(l.indices.toList())
        mp4(ordre.size, l.size / secondes, vers) { i -> l[ordre[i]].let { BitmapFactory.decodeByteArray(it, 0, it.size) } }
    }

    fun mp4(nombre: Int, parSeconde: Double, vers: File, image: (Int) -> Bitmap) {
        val premiere = image(0); val w = premiere.width / 16 * 16; val h = premiere.height / 16 * 16
        val temp = File(vers.path + ".partiel")
        val f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface); setInteger(MediaFormat.KEY_BIT_RATE, 6_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, maxOf(1, Math.round(parSeconde).toInt())); setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC); val m = MediaMuxer(temp.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var ecrites = 0
        try {
            c.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            val s = c.createInputSurface(); c.start()
            var piste = -1; val info = MediaCodec.BufferInfo()
            fun vider(attente: Int): Boolean {   // lit ce que l'encodeur a fini ; vrai à la toute fin
                while (true) {
                    val k = c.dequeueOutputBuffer(info, 200_000)
                    if (k == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) { piste = m.addTrack(c.outputFormat); m.start(); continue }
                    if (k == MediaCodec.INFO_TRY_AGAIN_LATER) return false
                    if (k < 0) continue
                    val fin = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                    if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                        info.presentationTimeUs = (ecrites * 1_000_000L / parSeconde).toLong()   // cadence exacte, quelle que soit la vitesse de l'encodeur
                        m.writeSampleData(piste, c.getOutputBuffer(k)!!, info); ecrites++
                    }
                    c.releaseOutputBuffer(k, false)
                    if (fin) return true
                    if (attente in 0..ecrites) return false
                }
            }
            val p = Paint(Paint.FILTER_BITMAP_FLAG)
            for (i in 0 until nombre) {
                val b = if (i == 0) premiere else image(i); val t = s.lockHardwareCanvas(); t.drawBitmap(b, null, RectF(0f, 0f, w.toFloat(), h.toFloat()), p); s.unlockCanvasAndPost(t)
                vider(maxOf(0, i - 1))
            }
            c.signalEndOfInputStream()
            var essais = 0; while (!vider(-1)) check(++essais < 50) { "La vidéo n'a pas pu être finie." }
            c.stop(); m.stop(); s.release()
        } finally { c.release(); try { m.release() } catch (e: Exception) { } }
        check(ecrites >= nombre * 8 / 10) { "Vidéo incomplète : $ecrites images sur $nombre." }
        check(temp.renameTo(vers)) { "Enregistrement de la vidéo impossible." }
    }

    fun gif(images: List<Bitmap>, centiemes: Int, vers: File) {
        val w = images[0].width; val h = images[0].height; val temp = File(vers.path + ".partiel")
        val pixels = images.map { b -> IntArray(w * h).also { b.getPixels(it, 0, w, 0, 0, w, h) } }
        val (palette, table) = palette(pixels)
        temp.outputStream().buffered().use { o ->
            fun mot(v: Int) { o.write(v and 255); o.write(v shr 8 and 255) }
            o.write("GIF89a".toByteArray()); mot(w); mot(h); o.write(0xF7); o.write(0); o.write(0)
            for (c in palette) { o.write(c shr 16 and 255); o.write(c shr 8 and 255); o.write(c and 255) }
            o.write(byteArrayOf(0x21, 0xFF.toByte(), 11)); o.write("NETSCAPE2.0".toByteArray()); o.write(byteArrayOf(3, 1, 0, 0, 0))   // tourne en boucle
            for (p in pixels) {
                o.write(byteArrayOf(0x21, 0xF9.toByte(), 4, 0)); mot(centiemes); o.write(0); o.write(0)
                o.write(0x2C); mot(0); mot(0); mot(w); mot(h); o.write(0)
                lzw(ByteArray(w * h) { i ->
                    val c = p[i]; val d = TRAME[(i / w and 3) * 4 + (i % w and 3)]   // trame légère : évite les bandes dans les dégradés
                    fun k(s: Int) = ((c shr s and 255) + d).coerceIn(0, 255) shr 3
                    table[k(16) shl 10 or (k(8) shl 5) or k(0)]
                }, o)
            }
            o.write(0x3B)
        }
        check(temp.renameTo(vers)) { "Enregistrement du GIF impossible." }
    }

    private val TRAME = intArrayOf(-4, 0, -3, 1, 2, -2, 3, -1, -3, 1, -4, 0, 3, -1, 2, -2)

    /** 256 couleurs choisies dans les images (coupe médiane), et la table de correspondance. */
    private fun palette(l: List<IntArray>): Pair<IntArray, ByteArray> {
        val n = IntArray(32768)
        for (p in l) for (i in p.indices step 7) { val c = p[i]; n[(c shr 19 and 31 shl 10) or (c shr 11 and 31 shl 5) or (c shr 3 and 31)]++ }
        class Boite(val c: List<Int>) {
            val poids = c.sumOf { n[it].toLong() }
            val axe: Int; val etendue: Int
            init { val e = intArrayOf(10, 5, 0).map { s -> c.maxOf { it shr s and 31 } - c.minOf { it shr s and 31 } }; etendue = e.max(); axe = intArrayOf(10, 5, 0)[e.indexOf(etendue)] }
        }
        val boites = mutableListOf(Boite((0 until 32768).filter { n[it] > 0 }))
        while (boites.size < 256) {
            val b = boites.filter { it.c.size > 1 }.maxByOrNull { it.poids * it.etendue } ?: break
            val t = b.c.sortedBy { it shr b.axe and 31 }; var s = 0L; var k = 0
            while (k < t.size - 1 && s + n[t[k]] <= b.poids / 2) s += n[t[k++]]
            k = k.coerceIn(1, t.size - 1); boites.remove(b); boites += Boite(t.subList(0, k)); boites += Boite(t.subList(k, t.size))
        }
        val p = IntArray(256)
        boites.forEachIndexed { i, b ->
            fun moy(s: Int) = ((b.c.sumOf { (it shr s and 31).toLong() * n[it] } * 255 / 31) / maxOf(1, b.poids)).toInt()
            p[i] = moy(10) shl 16 or (moy(5) shl 8) or moy(0)
        }
        val table = ByteArray(32768) { c ->
            val r = (c shr 10 and 31) * 255 / 31; val v = (c shr 5 and 31) * 255 / 31; val u = (c and 31) * 255 / 31; var m = Int.MAX_VALUE; var q = 0
            for (i in boites.indices) { val x = p[i]; val a = r - (x shr 16 and 255); val e = v - (x shr 8 and 255); val f = u - (x and 255); val d = 3 * a * a + 6 * e * e + f * f; if (d < m) { m = d; q = i } }
            q.toByte()
        }
        return p to table
    }

    private fun lzw(d: ByteArray, o: OutputStream) {
        o.write(8)
        val bloc = ByteArray(255); var nb = 0; var acc = 0; var bits = 0; var taille = 9
        fun octet(b: Int) { bloc[nb++] = b.toByte(); if (nb == 255) { o.write(255); o.write(bloc); nb = 0 } }
        fun code(c: Int) { acc = acc or (c shl bits); bits += taille; while (bits >= 8) { octet(acc and 255); acc = acc ushr 8; bits -= 8 } }
        val cles = IntArray(16384) { -1 }; val vals = IntArray(16384); var suivant = 258
        code(256); var pre = d[0].toInt() and 255
        for (i in 1 until d.size) {
            val c = d[i].toInt() and 255; val cle = pre shl 8 or c; var h = (cle * -1640531527) ushr 18
            while (cles[h] != -1 && cles[h] != cle) h = h + 1 and 16383
            if (cles[h] == cle) { pre = vals[h]; continue }
            code(pre)
            if (suivant < 4096) { cles[h] = cle; vals[h] = suivant; if (suivant == 1 shl taille) taille++; suivant++ }
            else { code(256); cles.fill(-1); suivant = 258; taille = 9 }
            pre = c
        }
        code(pre); code(257); if (bits > 0) octet(acc and 255)
        if (nb > 0) { o.write(nb); o.write(bloc, 0, nb) }
        o.write(0)
    }
}
