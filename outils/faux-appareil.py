"""Faux appareil photo USB pour les essais : Canon, Nikon, Nikon Z, Sony, Fujifilm ou autre marque.
Il parle le langage PTP décrit par la documentation libre de libgphoto2. Ce n'est PAS la preuve qu'un vrai appareil marche.
- 8791 : les paquets du câble USB (application Android)      - 8790 /ptp : une commande par requête (application iPhone)
- 8790 /marque/canon : branche un autre appareil             - /photo : le photographe appuie (RAW + JPEG)
- /brute : photo RAW seule                                   - /etat : photos prises et photos JPEG lues"""
import http.server, json, os, pathlib, socketserver, struct, threading
ICI = pathlib.Path(__file__).resolve().parent.parent
JPEG = (ICI / "android/app/src/androidTest/assets/gens.jpg").read_bytes()
OK, INCONNU, OCCUPE, POIGNEE, ERREUR, PARAMETRE = 0x2001, 0x2005, 0x2019, 0x2009, 0x2002, 0x201D
VERROU = threading.RLock()
USB = {"canon": (0x04A9, 0x32E1, "Canon EOS 2000D"), "nikon": (0x04B0, 0x0440, "NIKON D7500"), "nikonz": (0x04B0, 0x0450, "NIKON Z 6"),
       "sony": (0x054C, 0x0C33, "ILCE-7M4"), "fuji": (0x04CB, 0x02E3, "X-T4"), "autre": (0x04DA, 0x2382, "DC-S5")}
BASE = [0x1001, 0x1002, 0x1003, 0x1007, 0x1008, 0x1009, 0x101B]
PLUS = {"canon": [0x9110, 0x9114, 0x9115, 0x9116, 0x9117, 0x911A, 0x911D, 0x9128, 0x9129], "nikon": [0x90C7, 0x90C8, 0x9207], "nikonz": [0x941C, 0x90C8, 0x9207],
        "sony": [0x9201, 0x9202, 0x9205, 0x9207, 0x9209], "fuji": [0x100B], "autre": []}


def texte(t): return bytes([len(t) + 1]) + (t + "\0").encode("utf-16le")


class Appareil:
    def __init__(s, marque):
        s.marque, s.objets, s.annonces, s.memoire = marque, {}, [], []
        s.prises = s.lues = 0; s.refus = []
        s.distance = s.evenements = False; s.sony = 0
        for _ in range(3): s.ajouter(0x3801, JPEG, False)   # photos déjà sur la carte : jamais envoyées
        s.anciennes = set(s.objets)

    def ajouter(s, f, d, annoncer=True):
        n = 0x91900001 + len(s.objets); s.objets[n] = (f, d)
        if annoncer: s.annonces.append(n); s.memoire.append(n)
        return n

    def photo(s, brute_seule=False):
        s.prises += 0 if brute_seule else 1
        s.ajouter(0xB101 if s.marque in ("canon", "sony") else 0x3000, b"RAW" * 400_000)
        # Taille d'une vraie photo, et multiple de 512 une fois sur deux : le cas délicat du câble USB.
        if not brute_seule:
            # Canon : des zéros après la photo. Les autres : un vrai gros JPEG (blocs de commentaire au début).
            d = JPEG + bytes(6_000_000) if s.marque == "canon" else JPEG[:2] + (b"\xff\xfe\xff\xff" + b"x" * 65533) * 92 + JPEG[2:]
            s.ajouter(0x3801, d + bytes(-(len(d) + 12) % 512 + (s.prises % 2)))

    def fiche(s, n):
        f, d = s.objets[n]
        return struct.pack("<IHHIH", 0x10001, f, 0, len(d), 0x3808) + bytes(38) + texte(f"IMG_{n & 0xFFFF:04}.JPG") + texte("") * 3

    def repondre(s, code, p, sortie=b""):
        with VERROU:
            c, d = s._repondre(code, p + [0] * 3, sortie)
            if c not in (OK, OCCUPE): s.refus.append(f"{code:04X} -> {c:04X}")
            return c, d

    def _repondre(s, code, p, sortie):
        if code not in BASE + PLUS[s.marque]: return INCONNU, b""
        if code == 0x1001:
            ops = BASE + PLUS[s.marque]
            return OK, struct.pack("<HIH", 100, 6, 100) + texte("essai") + struct.pack("<H", 0) + struct.pack("<I", len(ops)) + b"".join(struct.pack("<H", o) for o in ops) + bytes(16) + texte("marque") + texte(USB[s.marque][2]) + texte("1") + texte("2")
        if code in (0x1002, 0x1003, 0x911D, 0x9117, 0x90C8): return OK, b""
        if code == 0x1007: return OK, struct.pack("<I", len(s.objets)) + b"".join(struct.pack("<I", n) for n in s.objets)
        if code in (0x1008, 0x1009, 0x101B):
            n = p[0]
            if s.marque == "sony" and n == 0xFFFFC001:
                if s.sony < 3 or not s.memoire: return POIGNEE, b""
                n = s.memoire[0]
            if n not in s.objets: return POIGNEE, b""
            if code == 0x1008: return OK, s.fiche(n)
            f, d = s.objets[n]
            if code == 0x1009:
                if n in s.memoire: s.memoire.remove(n)
                r, fini = d, True
            else:
                r = d[p[1]:p[1] + p[2]]; fini = p[1] + len(r) >= len(d)
            if fini and f == 0x3801: s.lues += 1
            if fini and n in s.anciennes: s.refus.append("ancienne photo lue")
            return OK, r
        # Canon
        if code == 0x9114: s.distance = p[0] != 0; return OK, b""
        if code == 0x9115: s.evenements = s.distance and p[0] != 0; return OK, b""
        if code == 0x9110: s.refus.append("réglage de l'appareil changé"); return OK, b""
        if code == 0x9116:
            r = b""
            if s.evenements:
                for n in s.annonces:
                    f, d = s.objets[n]; nom = b"IMG_%04d.JPG\0\0\0\0" % (n & 0xFFFF)
                    bloc = struct.pack("<IIIHHIII", 0xC181, n, 0x20001, f, 0, 0, 0, len(d)) + bytes(8) + nom
                    r += struct.pack("<I", 4 + len(bloc)) + bloc
                s.annonces = []
            return OK, r + struct.pack("<II", 8, 0)
        # Nikon
        if code == 0x90C7:
            l, s.annonces = s.annonces, []
            return OK, struct.pack("<H", len(l)) + b"".join(struct.pack("<HI", 0x4002, n) for n in l)
        if code == 0x941C:
            l, s.annonces = s.annonces, []
            return OK, struct.pack("<HH", len(l) * 2, 0) + b"".join(struct.pack("<HHI", 0x4002, 1, n) + struct.pack("<HHII", 0x4006, 2, 1, 2) for n in l)
        # Sony
        if code == 0x9201:
            if p[0] != s.sony + 1 and p[0] != s.sony: return PARAMETRE, b""
            s.sony = max(s.sony, p[0]); return OK, bytes(8)
        if code == 0x9202: return (OK, struct.pack("<HIHHI", 300, 2, 0xD215, 0x9209, 0)) if s.sony >= 2 else (ERREUR, b"")
        if code == 0x9209:
            if s.sony < 3: return ERREUR, b""
            m = len(s.memoire)
            return OK, struct.pack("<II", 2, 0) + struct.pack("<HHBBHHB", 0xD20D, 4, 1, 1, 0, 7, 0) + struct.pack("<HHBBHHB", 0xD215, 4, 0, 1, 0, 0x8000 + m if m else 0, 0)
        return INCONNU, b""


A = Appareil(os.environ.get("MARQUE", "canon"))


class Cable(socketserver.BaseRequestHandler):
    """Les blocs PTP, comme ils passent dans le câble : commande, données, réponse."""
    def exact(s, n):
        b = b""
        while len(b) < n:
            x = s.request.recv(n - len(b))
            if not x: raise ConnectionError
            b += x
        return b

    def bloc(s):
        t = struct.unpack("<I", s.exact(4))[0]
        return s.exact(t - 4)

    def handle(s):
        a = A; ouverte = False
        try:
            s.request.sendall(struct.pack("<HH", *USB[a.marque][:2]) + texte(USB[a.marque][2]))
            while True:
                b = s.bloc(); genre, code, numero = struct.unpack("<HHI", b[:8]); p = list(struct.unpack(f"<{(len(b) - 8) // 4}I", b[8:]))
                sortie = s.bloc()[8:] if code == 0x9110 else b""
                if a is not A: return   # débranché
                if code == 0x1002: ouverte = True
                c, d = a.repondre(code, p, sortie) if ouverte else (0x2003, b"")
                if d: s.request.sendall(struct.pack("<IHHI", 12 + len(d), 2, code, numero) + d)
                s.request.sendall(struct.pack("<IHHI", 12, 3, c, numero))
        except (ConnectionError, OSError): pass


class Web(http.server.BaseHTTPRequestHandler):
    def rep(s, d, code=OK, type_="application/octet-stream"):
        s.send_response(200); s.send_header("content-type", type_); s.send_header("X-Code", str(code)); s.send_header("content-length", str(len(d))); s.end_headers(); s.wfile.write(d)

    def do_POST(s):
        b = s.rfile.read(int(s.headers["content-length"])); t, _, code, _ = struct.unpack("<IHHI", b[:12])
        c, d = A.repondre(code, list(struct.unpack(f"<{(t - 12) // 4}I", b[12:t])), b[t:])
        s.rep(d, c)

    def do_GET(s):
        global A
        p = s.path.strip("/").split("/")
        with VERROU:
            if p[0] == "marque": A = Appareil(p[1])
            elif p[0] == "photo": A.photo()
            elif p[0] == "jpeg": return s.rep(JPEG + bytes(6_000_000), type_="image/jpeg")
            elif p[0] == "brute": A.photo(True)
            s.rep(json.dumps({"marque": A.marque, "vendeur": USB[A.marque][0], "nom": USB[A.marque][2], "prises": A.prises, "lues": A.lues, "refus": A.refus}).encode(), type_="application/json")

    def log_message(s, *a): pass


class Serveur(socketserver.ThreadingTCPServer): allow_reuse_address = True; daemon_threads = True


if __name__ == "__main__":
    threading.Thread(target=Serveur(("0.0.0.0", 8791), Cable).serve_forever, daemon=True).start()
    http.server.ThreadingHTTPServer(("0.0.0.0", 8790), Web).serve_forever()
