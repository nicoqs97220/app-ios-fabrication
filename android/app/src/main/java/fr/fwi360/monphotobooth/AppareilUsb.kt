package fr.fwi360.monphotobooth

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.hardware.usb.*
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.*
import java.io.File
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Le câble : un vrai appareil photo, ou le faux des essais (outils/faux-appareil.py). */
interface Cable {
    val vendeur: Int
    val nom: String
    fun ecrire(d: ByteArray)
    /** Octets reçus dans « d », 0 pour un paquet vide. */
    fun lire(d: ByteArray, delai: Int): Int
    fun fermer()
}

private class CableUsb(private val usb: UsbManager, a: UsbDevice) : Cable {
    override val vendeur = a.vendorId
    override val nom = a.productName ?: "Appareil photo"
    private val prise = prise(a)!!
    private val lien = usb.openDevice(a) ?: throw IOException("L'appareil photo ne s'ouvre pas.")
    private val entree = bout(prise, UsbConstants.USB_DIR_IN)!!; private val sortie = bout(prise, UsbConstants.USB_DIR_OUT)!!

    init { if (!lien.claimInterface(prise, true)) { lien.close(); throw IOException("L'appareil photo est pris par une autre application.") } }

    override fun ecrire(d: ByteArray) { if (lien.bulkTransfer(sortie, d, d.size, 5000) != d.size) throw IOException("L'appareil photo ne répond plus.") }
    override fun lire(d: ByteArray, delai: Int): Int = lien.bulkTransfer(entree, d, d.size, delai).also { if (it < 0) throw IOException("L'appareil photo ne répond plus.") }
    override fun fermer() { try { lien.releaseInterface(prise) } finally { lien.close() } }

    companion object {
        private fun bout(i: UsbInterface, sens: Int) = (0 until i.endpointCount).map(i::getEndpoint).firstOrNull { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == sens }
        /** Les appareils photo se présentent en « image fixe » (classe 6). */
        fun prise(a: UsbDevice) = (0 until a.interfaceCount).map(a::getInterface).firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_STILL_IMAGE && bout(it, UsbConstants.USB_DIR_IN) != null && bout(it, UsbConstants.USB_DIR_OUT) != null }
    }
}

/** Essais seulement : les mêmes blocs que dans le câble, par le réseau de la machine de fabrication. */
class CableEssai(adresse: String) : Cable {
    private val s = Socket().apply { soTimeout = 20000; connect(InetSocketAddress(adresse.substringBefore(':'), adresse.substringAfter(':').toInt()), 5000) }
    override val vendeur: Int; override val nom: String
    init {
        val t = ByteArray(5); lireTout(t); val b = ByteBuffer.wrap(t).order(ByteOrder.LITTLE_ENDIAN)
        vendeur = b.getShort(0).toInt() and 0xFFFF
        val n = ByteArray((t[4].toInt() and 0xFF) * 2); lireTout(n); nom = String(n, Charsets.UTF_16LE).trimEnd('\u0000')
    }
    private fun lireTout(d: ByteArray) { var o = 0; while (o < d.size) { val n = s.getInputStream().read(d, o, d.size - o); if (n < 0) throw IOException("débranché"); o += n } }
    override fun ecrire(d: ByteArray) { s.getOutputStream().apply { write(d); flush() } }
    override fun lire(d: ByteArray, delai: Int): Int = s.getInputStream().read(d).also { if (it < 0) throw IOException("L'appareil photo ne répond plus.") }
    override fun fermer() = s.close()
}

/**
 * Langage PTP des appareils photo, en écoute seule : il ne déclenche pas, ne change aucun réglage, et les originaux restent sur la carte.
 * Codes relevés dans la documentation libre de libgphoto2, les mêmes que sur iPhone (AppareilPhotoUSB.swift).
 */
class Ecoute(private val cable: Cable, private val noter: (String) -> Unit) {
    private class Objet(val poignee: Int, val format: Int, val aLiberer: Boolean = false)
    private var numero = 0
    private var reste = ByteArray(0)
    private val tampon = ByteArray(16384)
    private var commandes = emptySet<Int>()
    private var langue = "standard"
    private val vues = HashSet<Int>()
    private val objets = ArrayDeque<Objet>()
    private var cartePassee = false
    private var prochainTour = 0L
    var brutes = 0; private set
    var nom = cable.nom; private set

    private fun u16(d: ByteArray, o: Int) = (d[o].toInt() and 0xFF) or ((d[o + 1].toInt() and 0xFF) shl 8)
    private fun u32(d: ByteArray, o: Int) = u16(d, o) or (u16(d, o + 2) shl 16)
    private fun hexa(c: Int) = "0x%04X".format(c)

    /** Lit exactement n octets ; un bloc peut arriver en plusieurs paquets, ou être suivi d'un paquet vide. */
    private fun prendre(n: Int, vers: ByteArray?, delai: Int) {
        var o = 0; var vides = 0
        while (o < n) {
            if (reste.isEmpty()) { val k = cable.lire(tampon, delai); if (k == 0) { if (++vides > 50) throw IOException("L'appareil photo ne répond plus."); continue }; reste = tampon.copyOf(k) }
            val k = minOf(n - o, reste.size); if (vers != null) reste.copyInto(vers, o, 0, k)
            reste = if (k == reste.size) VIDE else reste.copyOfRange(k, reste.size); o += k
        }
    }

    private fun envoyer(code: Int, vararg p: Int, delai: Int = 8000, garder: Boolean = true): Pair<Int, ByteArray> {
        val t = if (code == 0x1002) 0 else ++numero
        cable.ecrire(ByteBuffer.allocate(12 + 4 * p.size).order(ByteOrder.LITTLE_ENDIAN).putInt(12 + 4 * p.size).putShort(1).putShort(code.toShort()).putInt(t).apply { p.forEach(::putInt) }.array())
        var donnees = VIDE; val tete = ByteArray(12)
        while (true) {
            prendre(12, tete, delai); val n = u32(tete, 0) - 12
            if (n < 0 || n > 200_000_000) throw IOException("Réponse illisible de l'appareil photo.")
            val corps = if (garder || u16(tete, 4) != 2) ByteArray(n) else null
            prendre(n, corps, delai)
            if (u32(tete, 8) != t) continue   // fin d'une demande abandonnée
            when (u16(tete, 4)) { 2 -> donnees = corps ?: VIDE; 3 -> return u16(tete, 6) to donnees }
        }
    }

    private fun exiger(quoi: String, code: Int, vararg p: Int) {
        for (essai in 1..20) { val r = envoyer(code, *p).first; if (r == OK) return; if (r != OCCUPE) throw IOException("L'appareil photo refuse : $quoi (${hexa(r)})."); Thread.sleep(200) }
        throw IOException("L'appareil photo reste occupé : $quoi.")
    }

    fun ouvrir() {
        val r = envoyer(0x1002, 1).first
        if (r != OK && r != 0x201E) throw IOException("L'appareil photo refuse la connexion (${hexa(r)}).")
        lirePresentation(envoyer(0x1001).second)
        langue = when {
            cable.vendeur == 0x04A9 && 0x9114 in commandes && 0x9115 in commandes && 0x9116 in commandes -> "canon"
            cable.vendeur == 0x04B0 && (0x90C7 in commandes || 0x941C in commandes) -> "nikon"
            cable.vendeur == 0x054C && 0x9201 in commandes -> "sony"
            else -> "standard"
        }
        noter("$nom : ${commandes.size} commandes, langage $langue")
        when (langue) {
            "canon" -> {
                exiger("écoute", 0x9114, if (nom.startsWith("Canon EOS M") && "M6 Mark II" !in nom) 0x15 else 1); exiger("suivi des photos", 0x9115, 1)
                for (i in 1..10) if (canon() == 0) break
                objets.clear()   // ce qui était déjà sur la carte
            }
            "nikon" -> { nikon(); objets.clear() }
            "sony" -> {
                exiger("connexion Sony 1", 0x9201, 1, 0, 0); exiger("connexion Sony 2", 0x9201, 2, 0, 0)
                for (i in 1..20) { val x = envoyer(0x9202, 0x12C, 1); if (x.first == OK && x.second.size > 2) break; Thread.sleep(100) }
                exiger("connexion Sony 3", 0x9201, 3, 0, 0)
            }
            else -> { carte(); if (cable.vendeur == 0x054C) noter("Sony : choisis « PC à distance » dans le menu USB de l'appareil") }
        }
    }

    private fun lirePresentation(d: ByteArray) {
        try {
            var o = 8; fun texte(): String { val n = d[o].toInt() and 0xFF; val t = String(d, o + 1, n * 2, Charsets.UTF_16LE).trimEnd('\u0000'); o += 1 + n * 2; return t }
            fun liste(): Set<Int> { val n = u32(d, o); val l = (0 until n).map { u16(d, o + 4 + 2 * it) }.toSet(); o += 4 + 2 * n; return l }
            texte(); o += 2; commandes = liste(); for (i in 1..4) liste(); texte(); texte().ifBlank { null }?.let { nom = it }
        } catch (x: IndexOutOfBoundsException) { noter("Présentation incomplète") }
    }

    private fun fiche(p: Int) {
        val (r, d) = envoyer(0x1008, p); if (r != OK || d.size < 12) return   // pas encore finie d'écrire : au prochain tour
        if (u16(d, 4) == 0x3001) { vues.add(p); return }
        if (objets.none { it.poignee == p }) objets.add(Objet(p, u16(d, 4)))
    }

    private fun canon(): Int {
        val (r, d) = envoyer(0x9116); if (r != OK) return 0
        var o = 0; var n = 0
        while (o + 8 <= d.size) {
            val t = u32(d, o); val c = u32(d, o + 4); if (t < 8 || o + t > d.size || c == 0) break
            n++
            if ((c == 0xC186 || c == 0xC1A9) && t >= 24) objets.add(Objet(u32(d, o + 8), u16(d, o + 12), true))
            else if ((c == 0xC181 || c == 0xC1A7 || c == 0xC1B6) && t >= 32 && u16(d, o + 16) != 0x3001) objets.add(Objet(u32(d, o + 8), u16(d, o + 16)))
            o += t
        }
        return n
    }

    private fun nikon() {
        if (0x90C7 in commandes) {
            val (r, d) = envoyer(0x90C7); if (r != OK || d.size < 2) return
            for (i in 0 until minOf(u16(d, 0), (d.size - 2) / 6)) if (u16(d, 2 + 6 * i) == 0x4002) u32(d, 4 + 6 * i).let { if (it != -65535) fiche(it) }
        } else {
            val (r, d) = envoyer(0x941C); if (r != OK || d.size < 4) return
            var o = 4
            for (i in 0 until u16(d, 0)) { if (o + 4 > d.size) break; val p = u16(d, o + 2); if (p > 5 || o + 4 + 4 * p > d.size) break; if (u16(d, o) == 0x4002 && p >= 1) fiche(u32(d, o + 4)); o += 4 + 4 * p }
        }
    }

    /** Sony lève un drapeau (réglage D215 au-dessus de 8000) quand une photo attend ; elle se lit toujours au même endroit. */
    private fun sony() {
        val (r, d) = envoyer(0x9209); if (r != OK) return
        for (o in 0..d.size - 10) if (d[o] == 0x15.toByte() && d[o + 1] == 0xD2.toByte() && u16(d, o + 2) == 4) { if (u16(d, o + 8) > 0x8000) fiche(SONY); return }
    }

    /** Autres marques : compare la carte à ce qu'on connaît déjà. Le premier passage note ce qui s'y trouve. */
    private fun carte() {
        val (r, d) = envoyer(0x1007, -1, 0, 0, delai = 30000); if (r != OK || d.size < 4) return
        val l = (0 until minOf(u32(d, 0), (d.size - 4) / 4)).map { u32(d, 4 + 4 * it) }
        if (!cartePassee) { cartePassee = true; vues.addAll(l); noter("${l.size} fichiers déjà sur la carte"); return }
        for (p in l) if (p !in vues) fiche(p)
    }

    /** La prochaine photo JPEG, ou rien pour l'instant. */
    fun suivante(): ByteArray? {
        if (objets.isEmpty()) when (langue) {
            "canon" -> canon(); "nikon" -> nikon(); "sony" -> sony()
            else -> if (System.currentTimeMillis() >= prochainTour) { prochainTour = System.currentTimeMillis() + 1200; carte() }
        }
        while (objets.isNotEmpty()) {
            val o = objets.first()
            if (o.poignee in vues) { objets.removeFirst(); continue }
            val jpeg = o.format == 0x3801 || o.format == 0x3808
            if (!jpeg && langue != "sony") { objets.removeFirst(); vues.add(o.poignee); if (o.aLiberer) envoyer(0x9117, o.poignee); brutes++; continue }
            var r = OCCUPE to VIDE
            for (essai in 1..20) { r = envoyer(0x1009, o.poignee, delai = 30000, garder = jpeg); if (r.first != OCCUPE) break; Thread.sleep(100) }
            if (r.first != OK) throw IOException("La photo n'est pas arrivée (${hexa(r.first)}).")   // elle reste dans la liste et sera redemandée
            objets.removeFirst(); if (o.poignee != SONY) vues.add(o.poignee); if (o.aLiberer) envoyer(0x9117, o.poignee)
            val d = r.second
            if (d.size > 3 && d[0] == 0xFF.toByte() && d[1] == 0xD8.toByte()) { brutes = 0; noter("Photo reçue : ${d.size / 1024} Ko"); return d }
            brutes++
        }
        return null
    }

    fun fermer() { try { if (langue == "canon") { envoyer(0x9115, 0, delai = 1000); envoyer(0x9114, 0, delai = 1000) }; envoyer(0x1003, delai = 1000) } catch (x: Exception) { } }

    private companion object { const val OK = 0x2001; const val OCCUPE = 0x2019; const val SONY = 0xFFFFC001.toInt(); val VIDE = ByteArray(0) }
}

enum class EtatUsb { ABSENT, REFUSE, CONNEXION, PRET, ERREUR }

/** Appareil photo branché : trouvé, autorisé, écouté, et rebranché tout seul. */
object AppareilUsb {
    var etat by mutableStateOf(EtatUsb.ABSENT); private set
    var nom by mutableStateOf(""); private set
    var erreur by mutableStateOf(""); private set
    var brutes by mutableStateOf(0); private set
    val lignes = mutableStateListOf<String>()
    /** Adresse du faux appareil, dans la version d'essai seulement. */
    var essai: String? = null
    @Volatile private var demander = true

    fun autoriser() { demander = true }

    private suspend fun dire(e: EtatUsb, t: String = "") = withContext(Dispatchers.Main) { etat = e; if (e == EtatUsb.PRET || e == EtatUsb.CONNEXION) nom = t else if (e == EtatUsb.ERREUR) erreur = t }

    private suspend fun trouver(c: Context): Cable? {
        if (BuildConfig.DEBUG) essai?.let { return CableEssai(it) }
        val usb = c.getSystemService(Context.USB_SERVICE) as? UsbManager ?: return null
        val a = usb.deviceList.values.firstOrNull { CableUsb.prise(it) != null } ?: run { demander = true; dire(EtatUsb.ABSENT); return null }
        if (!usb.hasPermission(a)) {
            if (demander) { demander = false; usb.requestPermission(a, PendingIntent.getBroadcast(c, 0, Intent("${c.packageName}.USB").setPackage(c.packageName), PendingIntent.FLAG_IMMUTABLE)) }
            dire(EtatUsb.REFUSE); return null
        }
        return CableUsb(usb, a)
    }

    /** Tourne tant que l'écran est ouvert ; chaque photo est traitée avant de demander la suivante. */
    suspend fun recevoir(c: Context, traiter: suspend (ByteArray) -> Unit) = withContext(Dispatchers.IO) {
        demander = true
        try {
            while (isActive) {
                var cable: Cable? = null; var ecoute: Ecoute? = null
                try {
                    cable = trouver(c); if (cable == null) { delay(1000); continue }
                    dire(EtatUsb.CONNEXION, cable.nom)
                    val e = Ecoute(cable) { t -> android.util.Log.i("MPP", "appareil : $t"); launch(Dispatchers.Main) { lignes.add(t); if (lignes.size > 40) lignes.removeAt(0) } }
                    ecoute = e; e.ouvrir(); dire(EtatUsb.PRET, e.nom)
                    while (isActive) {
                        val d = e.suivante(); if (e.brutes != brutes) withContext(Dispatchers.Main) { brutes = e.brutes }
                        if (d != null) traiter(d) else delay(250)
                    }
                } catch (x: CancellationException) { throw x } catch (x: Exception) {
                    android.util.Log.w("MPP", "appareil photo", x); dire(EtatUsb.ERREUR, x.message ?: "L'appareil photo ne répond plus."); delay(2000)
                } finally { ecoute?.fermer(); try { cable?.fermer() } catch (x: Exception) { } }
            }
        } finally { withContext(NonCancellable) { dire(EtatUsb.ABSENT) } }
    }

    /** Photo entière, redressée, 3000 points au plus grand côté : assez pour un tirage A4. L'original reste sur la carte. */
    fun entiere(d: ByteArray, vers: File) {
        var i = Dessin.lire(d, 3000) ?: throw IllegalStateException("Photo illisible.")
        val m = maxOf(i.width, i.height); if (m > 3000) i = Bitmap.createScaledBitmap(i, i.width * 3000 / m, i.height * 3000 / m, true)
        val t = File(vers.path + ".partiel"); t.outputStream().use { check(i.compress(Bitmap.CompressFormat.JPEG, 90, it)) { "Enregistrement de la photo impossible." } }
        check(t.renameTo(vers)) { "Enregistrement de la photo impossible." }
    }
}
