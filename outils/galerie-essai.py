"""Galerie d'essai (jamais la vraie) : répond comme le serveur pour l'essai complet dans le simulateur."""
import http.server, json, re, sys, urllib.parse
A = "http://localhost:8787"
F = {}
RETIRES = set()

class H(http.server.BaseHTTPRequestHandler):
    def rep(s, code, corps=b"", type_="application/json"):
        if not isinstance(corps, bytes):
            corps = json.dumps(corps).encode()
        s.send_response(code); s.send_header("content-type", type_); s.send_header("content-length", str(len(corps))); s.end_headers(); s.wfile.write(corps)

    def lire(s):
        return s.rfile.read(int(s.headers.get("content-length") or 0))

    def do_PUT(s):
        d = s.lire(); p = urllib.parse.unquote(s.path).strip("/").split("/")
        if p[0] == "envoi" and len(p) == 4 and re.fullmatch(r"[A-Za-z0-9.-]+", p[3]):
            F[(p[2], p[3])] = (d, s.headers.get("content-type") or "")
            return s.rep(200, {"video": f"{A}/v/{p[2]}/{p[3]}", "galerie": f"{A}/g/{p[2]}"})
        s.rep(200, {"ok": True})

    def do_POST(s):
        d = s.lire(); p = s.path.strip("/").split("/")
        if p[0] == "connexion":
            i = json.loads(d)["identifiant"]
            return s.rep(200, {"ok": True, "nom": "Essai", "identifiant": i, "role": i, "session": "essai", "cle": "essai"})
        if p[0] == "client":   # compte d'essai de Mon Photobooth Perso (version Android)
            return s.rep(200, {"ok": True, "identifiant": "essai1", "pseudo": "essai1", "nom": "Essai", "fin": 4102444800000, "coupe": False,
                               **({"code": "12345678", "cle": "essai"} if p[1] == "inscription" else {})})
        if len(p) == 5 and p[2] == "retirer":
            RETIRES.add((p[3], p[4]))
        s.rep(200, {"ok": True})

    def do_GET(s):
        p = s.path.split("?")[0].strip("/").split("/")
        if p[0] == "tarifs":
            return s.rep(200, {"durees": [{"id": "jour", "titre": "Un jour", "prix": 19.99}]})
        if p[0] == "l":
            t = {f: len(v[0]) for (e, f), v in F.items() if e == p[1]}
            return s.rep(200, {"fichiers": list(t), "tailles": t, "visibles": [f for f in t if (p[1], f) not in RETIRES]})
        if p[0] in "vf" and len(p) == 3 and (p[1], p[2]) in F:
            return s.rep(200, *F[(p[1], p[2])])
        s.rep(404, {"erreur": "absent"})

http.server.ThreadingHTTPServer(("127.0.0.1", 8787), H).serve_forever()
