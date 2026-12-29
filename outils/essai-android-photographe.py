"""Mode photographe dans l'application Android normale, avec le faux appareil photo (outils/faux-appareil.py) au bout du câble.
Pas la preuve qu'un vrai appareil marche : la preuve que chaque façon d'annoncer une photo est comprise, sans doublon ni oubli."""
import importlib.util, json, pathlib, time, urllib.request
s = importlib.util.spec_from_file_location("reel", pathlib.Path(__file__).with_name("essai-android-reel.py")); r = importlib.util.module_from_spec(s); s.loader.exec_module(r)


def faux(p): return json.loads(urllib.request.urlopen("http://localhost:8790/" + p, timeout=20).read())


def cadre():
    """L'interrupteur est au bout de la ligne. Avec le cadre, la photo passe aussi par le retrait du fond et la beauté."""
    b = r.chercher("Mettre le cadre de l'événement"); r.adb("shell", "input", "tap", "985", str((b[1] + b[3]) // 2 + 20)); time.sleep(1)


def lire(debut):
    return next((t for t, _ in r.ecran() if t.startswith(debut)), "")


r.adb("shell", "pm", "clear", r.P); r.adb("shell", "pm", "grant", r.P, "android.permission.CAMERA"); r.http(f"/fin/{int(time.time() * 1000) + 5 * 3600_000}")
faux("marque/canon")
for _essai in range(3):  # démarrage à froid parfois lent sur l'émulateur : on relance l'app si l'accueil ne monte pas
    r.adb("shell", "am", "start", "-W", "-n", r.P + "/.MainActivity", "--es", "cable", "10.0.2.2:8791")
    try:
        r.attendre("Préparer mon premier événement", 45); break
    except SystemExit:
        if _essai == 2: raise
        time.sleep(3)
r.toucher("Préparer mon premier événement"); r.attendre("Ton nom"); r.ecrire("Ton nom", "Lea Essai"); r.ecrire("Adresse mail", "essai@example.com")
r.toucher("Créer mon compte"); r.attendre("Ton compte est prêt"); r.toucher("Continuer"); r.attendre("Nouvel événement"); r.ecrire("Nom de l'événement", "Mariage"); r.toucher("Couleur"); r.toucher("Moyen"); r.toucher("Enregistrer")
r.attendre("Lancer le photobooth"); r.vue("photographe-0-fiche"); r.toucher("Mode photographe"); total = 0; rate = []
for m in ("canon", "nikon", "nikonz", "sony", "fuji", "autre"):
    a = faux("marque/" + m); r.attendre(a["nom"] + " : prends tes photos", 60)
    if m in ("nikon", "nikonz"): cadre()   # allumé pour Nikon, éteint ensuite
    for _ in range(3): faux("photo"); time.sleep(0.4)
    total += 3; fin = time.time() + 90
    while time.time() < fin and faux("etat")["lues"] < 3: time.sleep(1)
    time.sleep(4); faux("brute"); faux("brute"); time.sleep(5); e = faux("etat")
    r.adb("shell", "input", "swipe", "540", "800", "540", "2100", "250"); r.adb("shell", "input", "swipe", "540", "800", "540", "2100", "250"); time.sleep(1); recu = lire("Photos reçues"); alerte = bool(lire("L'appareil n'envoie que du RAW"))
    ok = e["lues"] == 3 and not e["refus"] and recu == f"Photos reçues : {total}" and alerte
    print("OK   " if ok else "ECHEC", m, recu, "attendu", total, "| lues", e["lues"], "| refus", e["refus"], "| RAW signalé", alerte, flush=True)
    if not ok: rate.append(m)
    r.vue("photographe-" + m)
r.attendre("Tout est en ligne", 90); r.vue("photographe-fin")
r.direct("Retour"); r.attendre("Lancer le photobooth"); r.chercher(f"{total} souvenirs"); r.vue("photographe-vignettes")
if rate or not r.adb("shell", "pidof", r.P).strip(): raise SystemExit(f"ECHEC : {rate}")
import os
os.makedirs("vues/photos", exist_ok=True)
for ref, f in json.loads(r.http("/noms"))["noms"]: open(f"vues/photos/{f}", "wb").write(r.http(f"/v/{ref}/{f}"))
print("FIN")
