"""Parcours d'un client dans l'application Android normale, touchée par adb comme avec un doigt.
Sans l'outil d'essai de Compose : lui change le fil sur lequel l'application travaille, donc cache ou invente des défauts."""
import re, subprocess, sys, time, urllib.request
import xml.etree.ElementTree as ET
P = "fr.fwi360.monphotobooth"
SERVEUR = "http://localhost:8787"


def adb(*a, t=60):
    return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=t, errors="replace").stdout


def http(u):
    return urllib.request.urlopen(SERVEUR + u, timeout=20).read()


def ecran():
    """Tous les éléments affichés : (texte ou description, rectangle)."""
    for _ in range(6):
        adb("shell", "uiautomator", "dump", "/sdcard/e.xml")
        try:
            r = ET.fromstring(adb("exec-out", "cat", "/sdcard/e.xml"))
        except ET.ParseError:
            time.sleep(1); continue
        l = []
        for n in r.iter("node"):
            b = [int(x) for x in re.findall(r"-?\d+", n.get("bounds", ""))]
            for t in (n.get("text"), n.get("content-desc")):
                if t: l.append((t, b))
        if l: return l
        time.sleep(1)
    return []


def vue(nom):
    with open(f"vues/{nom}.png", "wb") as f:
        f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)


def attendre(t, s=30, exact=False):
    fin = time.time() + s
    while True:
        l = ecran()
        for x, b in l:
            if (x == t if exact else t in x) and b[3] > b[1]: return b
            if "isn't responding" in x:
                w = [c for y, c in l if y == "Wait"]
                if w: adb("shell", "input", "tap", str((w[0][0] + w[0][2]) // 2), str((w[0][1] + w[0][3]) // 2))
        if time.time() > fin: raise SystemExit(f"ECHEC : « {t} » absent ; à l'écran : {[x for x, _ in l][:40]}")
        time.sleep(0.5)


def clavier():
    if "mInputShown=true" in adb("shell", "dumpsys", "input_method"): adb("shell", "input", "keyevent", "4"); time.sleep(1)


def chercher(t, exact=True):
    """Fait défiler jusqu'à voir l'élément en entier, au-dessus de la barre du bas."""
    clavier()
    for sens in (1, -1):
        for _ in range(14):
            for x, b in ecran():
                if (x == t if exact else t in x) and b[3] - b[1] > 20 and 230 < b[1] and b[3] < 2280: return b
            adb("shell", "input", "swipe", "540", *(("1700", "540", "1050") if sens == 1 else ("1050", "540", "1700")), "400"); time.sleep(0.7)
    vue("reel-absent")
    raise SystemExit(f"ECHEC : « {t} » introuvable ; à l'écran : {[x for x, _ in ecran()][:40]}")


def appuyer(b): adb("shell", "input", "tap", str((b[0] + b[2]) // 2), str((b[1] + b[3]) // 2)); time.sleep(0.8)
def toucher(t, exact=True): appuyer(chercher(t, exact))
def direct(t, s=30): appuyer(attendre(t, s, True))
def ecrire(champ, t): toucher(champ); adb("shell", "input", "text", t.replace(" ", "%s")); time.sleep(0.8); clavier()
def dire(x): print("OK   ", x, flush=True)


def parcours(k):
    adb("shell", "pm", "clear", P); adb("shell", "pm", "grant", P, "android.permission.CAMERA"); http("/fin/0")
    adb("shell", "am", "start", "-W", "-n", P + "/.MainActivity"); attendre("Préparer mon premier événement", 60)
    toucher("Préparer mon premier événement"); attendre("Ton nom"); ecrire("Ton nom", "Lea Essai"); ecrire("Adresse mail", "essai@example.com")
    toucher("Créer mon compte"); attendre("Ton compte est prêt"); vue(f"reel{k}-1-compte"); dire("compte créé")
    toucher("Continuer"); attendre("Nouvel événement"); ecrire("Nom de l'événement", "Anniversaire")
    toucher("Boomerang"); toucher("GIF"); vue(f"reel{k}-1b-formulaire")
    toucher("Enregistrer"); attendre("Lancer le photobooth"); dire("événement enregistré")
    toucher("Essayer en démo, gratuitement"); direct("Prendre la photo", 40)
    attendre("C'était une démo", 120); attendre("reste en ligne 24 heures", 40); vue(f"reel{k}-2-demo"); dire("démo photo, mise en ligne")
    toucher("Terminer"); http(f"/fin/{int(time.time() * 1000) + 5 * 3600_000}")
    # Passage en arrière-plan, puis fermeture par Android (manque de mémoire) : on doit revenir sur l'événement.
    adb("shell", "input", "keyevent", "3"); time.sleep(3); adb("shell", "am", "kill", P); time.sleep(1); dire("fermée par Android" if not adb("shell", "pidof", P).strip() else "pas fermée")
    adb("shell", "am", "start", "-W", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER", "-n", P + "/.MainActivity"); attendre("Lancer le photobooth", 40); attendre("Il te reste", 40); dire("durée reçue au retour dans l'application")
    toucher("Lancer le photobooth"); types = ("Photo", "Boomerang", "GIF")
    for t in types:
        direct(t, 40); attendre("Prendre la photo" if t == "Photo" else f"Lancer le {t}", 40); time.sleep(3)
        direct("Prendre la photo" if t == "Photo" else f"Lancer le {t}")
        attendre("C'est en ligne", 150); vue(f"reel{k}-3-{t}"); dire(f"{t} : pris et en ligne"); direct("Suivant")
    direct("Fermer"); attendre("Lancer le photobooth")
    for f in ("photo.jpg", "boomerang.mp4", "gif.gif"): chercher(f, False)
    vue(f"reel{k}-4-vignettes"); dire("les 3 vignettes sont affichées")
    direct("Retour"); attendre("Contact et assistance"); toucher("Contact et assistance"); ecrire("Que s'est-il passé ?", "Essai reel")
    toucher("Envoyer à 360 FWI"); attendre("Message envoyé"); assert b"Essai reel" in http("/messages"); vue(f"reel{k}-5-contact"); dire("message d'assistance reçu")


if __name__ == "__main__":
    for k in range(int(sys.argv[1])):
        try:
            parcours(k + 1)
        except BaseException:
            vue(f"reel{k + 1}-ECHEC"); raise
        if not adb("shell", "pidof", P).strip(): raise SystemExit("ECHEC : l'application s'est arrêtée")
        dire(f"parcours {k + 1} complet")
    print("FIN")
