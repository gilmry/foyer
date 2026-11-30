"""API du cockpit Foyer, v0 sur un poste (ADR-007 de kit-actix, points 5 et 6 ; pilote/signaux.md, règle 5).

    POST /api/signaux                 un signal signé d'une source déclarée → instance, file ou question au PO
    GET  /api/pilotes                 les instances : produit, porte · phase, persona, skill, qui en répond, état
    POST /api/pilotes/{p}/arreter     arrêter l'instance d'un produit (en-tête X-Foyer-Cockpit exigé)
    GET  /api/journal                 ce que le cockpit a reçu, refusé, routé (jamais le texte d'un signal)
    GET  /api/portefeuille            chaque produit : porte, phase, gates rouges, versions, échéances,
                                      sonde, arbitrages ouverts, couverture, alertes (point 2)

L'API ne voit pas le socket Docker et n'écrit dans aucun dépôt : elle lit les journaux des produits
en lecture seule, et demande au lanceur, seule pièce qui agit, de démarrer ou d'arrêter un agent.
Elle relève aussi les sondes déclarées (le poste n'ouvre aucun port vers l'extérieur).
"""
from __future__ import annotations

import hashlib
import hmac
import http.client
import json
import os
import re
import sys
import threading
import time
import urllib.request
from datetime import date, datetime, timezone
from pathlib import Path

from fastapi import FastAPI, Header, Request
from fastapi.responses import JSONResponse

sys.path.insert(0, str(Path(__file__).parent))
from config import charger  # noqa: E402
from portefeuille import Seuils, collecter  # noqa: E402
from routage import lire_table  # noqa: E402

FOYER = Path(os.environ.get("FOYER_DEPOT", "/foyer"))
ETAT = Path(os.environ.get("COCKPIT_ETAT", "/etat"))
PRODUITS_RO = Path("/produits")          # chaque dépôt, monté en lecture seule
ROUTES = lire_table(FOYER)
PRODUITS = charger(Path(os.environ.get("COCKPIT_PRODUITS", "/config/produits.json")), ROUTES)
SEUILS = Seuils.depuis_env()
INTERVALLE = float(os.environ.get("COCKPIT_INTERVALLE", "3"))
FENETRE = 300                            # secondes de dérive admises pour l'horodatage signé
REFERENCE = re.compile(r"^[A-Za-z0-9#._:-]{1,64}$")
VERROU = threading.Lock()
SONDES: dict[str, str] = {}              # produit/source → vert | rouge
TOUR = {"numero": 0, "etape": "pas-commence", "depuis": ""}   # témoin de la boucle de fond

(ETAT / "api").mkdir(parents=True, exist_ok=True)
JOURNAL = ETAT / "api" / "journal.jsonl"
FILE = ETAT / "api" / "file.json"

app = FastAPI(title="Cockpit Foyer", docs_url=None, redoc_url=None, openapi_url=None)


def maintenant() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def journal(evenement: str, **champs: str) -> None:
    """Une ligne de forme fermée : jamais de corps de requête, jamais de texte de signal."""
    ligne = {"quand": maintenant(), "evenement": evenement}
    for k, v in champs.items():
        ligne[k] = v if isinstance(v, (int, type(None))) or re.fullmatch(r"[A-Za-z0-9#._:/ -]{0,80}", str(v)) else "illisible"
    with VERROU, JOURNAL.open("a", encoding="utf-8") as f:
        f.write(json.dumps(ligne, ensure_ascii=False) + "\n")


def lire_file() -> list[dict]:
    try:
        return json.loads(FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []


def ecrire_file(file: list[dict]) -> None:
    tmp = FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(file, ensure_ascii=False), encoding="utf-8")
    tmp.replace(FILE)


def lanceur(methode: str, chemin: str, corps: dict | None = None) -> tuple[int, dict]:
    c = http.client.HTTPConnection("lanceur", 8090, timeout=20)
    try:
        brut = json.dumps(corps).encode() if corps is not None else None
        c.request(methode, chemin, body=brut, headers={"Content-Type": "application/json"})
        r = c.getresponse()
        return r.status, json.loads(r.read() or b"{}")
    except (OSError, ValueError):
        return 503, {}
    finally:
        c.close()


def libre(produit: str, etats: dict | None = None) -> bool:
    etats = etats if etats is not None else lanceur("GET", "/etat")[1]
    return not etats.get(produit, {}).get("en_marche", True)


def aiguiller(produit: str, type_: str, source: str, reference: str) -> tuple[int, dict]:
    """Une instance si le produit est libre et que rien n'attend avant ; sinon la file (règle 5.6)."""
    with VERROU:
        file = lire_file()
        attend = any(s["produit"] == produit for s in file)
        if not attend and libre(produit):
            code, o = lanceur("POST", "/lancer", {"produit": produit, "type": type_, "source": source, "reference": reference})
            if code == 403:   # refus pour de bon : la configuration ou la table l'excluent
                return 502, {"statut": "refus-lanceur", "code": code}
            if code != 201:   # occupé, ou lanceur et agent pas encore prêts : le signal attend
                attend = True
        else:
            attend = True
        if attend:
            file.append({"produit": produit, "type": type_, "source": source, "reference": reference,
                         "rang": ROUTES[type_].rang, "recu": maintenant()})
            file.sort(key=lambda s: (s["rang"], s["recu"]))   # règle 4 : le rang, puis le plus ancien
            ecrire_file(file)
    if attend:
        journal("en-file", produit=produit, type=type_, source=source, reference=reference)
        return 202, {"statut": "en-file", "produit": produit, "type": type_}
    journal("instancie", produit=produit, type=type_, source=source, reference=reference,
            persona=" ".join(o["personas"]) or "celui-de-la-phase", pour=o["pour"])
    return 201, {"statut": "instancie", "ordre": o}


@app.post("/api/signaux")
async def signal(requete: Request,
                 x_foyer_produit: str = Header(""), x_foyer_source: str = Header(""),
                 x_foyer_horodatage: str = Header(""), x_foyer_signature: str = Header("")):
    corps = await requete.body()
    produit = PRODUITS.get(x_foyer_produit)
    source = produit.sources.get(x_foyer_source) if produit else None
    secret = os.environ.get(source.variable_secret(produit.nom), "") if source else ""
    if not source or len(secret) < 32:
        journal("refus", motif="source-inconnue")
        return JSONResponse({"statut": "refus"}, 401)
    try:
        if abs(time.time() - int(x_foyer_horodatage)) > FENETRE:
            raise ValueError
    except ValueError:
        journal("refus", motif="horodatage", produit=produit.nom, source=source.nom)
        return JSONResponse({"statut": "refus"}, 401)
    attendu = "sha256=" + hmac.new(secret.encode(), x_foyer_horodatage.encode() + b"." + corps, hashlib.sha256).hexdigest()
    if not hmac.compare_digest(attendu, x_foyer_signature):
        journal("refus", motif="signature", produit=produit.nom, source=source.nom)
        return JSONResponse({"statut": "refus"}, 401)
    if len(corps) > 4096:
        return JSONResponse({"statut": "refus", "motif": "trop long"}, 413)
    try:
        donnees = json.loads(corps)
        type_ = donnees["type"]
        if not isinstance(type_, str):
            raise ValueError
    except (ValueError, KeyError, TypeError):
        journal("refus", motif="forme", produit=produit.nom, source=source.nom)
        return JSONResponse({"statut": "refus"}, 400)
    ref = donnees.get("reference")
    reference = ref if isinstance(ref, str) and REFERENCE.match(ref) else "sans-reference"
    # Le reste du corps (texte d'un avis, d'une issue…) n'est ni lu, ni gardé, ni transmis.
    if type_ not in source.types:
        journal("question-po", produit=produit.nom, source=source.nom, motif="type-non-declare-par-la-source")
        return JSONResponse({"statut": "question-po"}, 202)
    code, reponse = aiguiller(produit.nom, type_, source.nom, reference)
    return JSONResponse(reponse, code)


def etat_arbitrage(produit: str, depuis: str | None) -> bool:
    """Un arbitrage ouvert dans le journal du produit depuis le démarrage, et pas encore tranché."""
    chemin = PRODUITS_RO / produit / ".foyer" / "evenements.jsonl"
    try:
        lignes = chemin.read_text(encoding="utf-8").splitlines()[-200:]
    except OSError:
        return False
    ouverts: set[str] = set()
    for l in lignes:
        try:
            e = json.loads(l)
        except ValueError:
            continue
        # Le journal est à la seconde : un arbitrage écrit dans la seconde du démarrage peut venir de
        # l'instance précédente (arrêt et relance de la file dans la même seconde). Il ne compte que
        # s'il est postérieur ; une instance n'atteint pas un point irréversible dans sa première seconde.
        if e.get("type") != "arbitrage" or (depuis and str(e.get("quand", ""))[:19] <= depuis[:19]):
            continue
        if e.get("statut") == "ouvert":
            ouverts.add(str(e.get("nom")))
        elif e.get("statut") == "tranche":
            ouverts.discard(str(e.get("nom")))
    return bool(ouverts)


def lire_ordre(produit: str) -> dict:
    try:
        return json.loads((ETAT / "ordres" / produit / "ordre.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


@app.get("/api/pilotes")
def pilotes():
    _, etats = lanceur("GET", "/etat")
    file = lire_file()
    sortie = []
    for nom, p in PRODUITS.items():
        e = etats.get(nom, {})
        o = lire_ordre(nom)
        if e.get("en_marche"):
            statut = "en-attente-arbitrage" if etat_arbitrage(nom, e.get("depuis")) else "au-travail"
        elif o:
            statut = "terminee"
        else:
            statut = "aucune"
        sondes = [SONDES.get(f"{nom}/{s.nom}", "inconnue") for s in p.sources.values() if s.releve]
        sortie.append({
            "produit": nom, "etat": statut, "depuis": e.get("depuis") if e.get("en_marche") else e.get("fin"),
            "ordre": {k: o.get(k) for k in ("type", "source", "reference", "porte", "phase", "personas",
                                             "skills", "role", "pour", "harnais", "quand")} if o else None,
            "origine": "automatique" if o else None,
            "en_file": sum(1 for s in file if s["produit"] == nom),
            "sonde": "rouge" if "rouge" in sondes else ("vert" if sondes else None),
        })
    return {"pilotes": sortie}


@app.post("/api/pilotes/{produit}/arreter")
def arreter(produit: str, x_foyer_cockpit: str = Header("")):
    # En-tête propre au cockpit : un site tiers ne peut pas l'envoyer sans contrôle préalable CORS,
    # que l'API ne répond jamais. Ce n'est pas une authentification (point ouvert, VPS).
    if x_foyer_cockpit != "arreter" or produit not in PRODUITS:
        return JSONResponse({"statut": "refus"}, 403)
    code, r = lanceur("POST", "/arreter", {"produit": produit})
    journal("arret", produit=produit, code=code)
    return JSONResponse(r, 200 if code == 200 else 502)


@app.get("/api/journal")
def lire_journal():
    try:
        lignes = JOURNAL.read_text(encoding="utf-8").splitlines()[-50:]
    except OSError:
        lignes = []
    return {"journal": [json.loads(l) for l in lignes]}


@app.get("/api/portefeuille")
def portefeuille():
    aujourdhui = date.today()
    lignes = []
    for nom, p in PRODUITS.items():
        sondes = [SONDES.get(f"{nom}/{s.nom}", "inconnue") for s in p.sources.values() if s.releve]
        sonde = "rouge" if "rouge" in sondes else ("vert" if "vert" in sondes else None)
        lignes.append({"produit": nom, **collecter(PRODUITS_RO / nom, p.po, p.astreintes, sonde, aujourdhui, SEUILS, FOYER)})
    return {"portefeuille": lignes, "seuils": vars(SEUILS)}


@app.get("/api/sante")
def sante():
    return {"statut": "ok", "produits": len(PRODUITS), "types": len(ROUTES), "tour": dict(TOUR)}


def relever() -> None:
    """Boucle de fond : relève des sondes déclarées, puis passage de la file aux produits libres."""
    while True:
        try:
            tour()
        except Exception as e:   # noqa: BLE001 — la boucle ne meurt pas d'un tour raté
            print(f"cockpit : tour de relève en échec : {type(e).__name__}", flush=True)
        time.sleep(INTERVALLE)


def etape(nom: str) -> None:
    TOUR.update(etape=nom, depuis=maintenant())


def tour() -> None:
    """Un tour : relève des sondes, puis la tête de file de chaque produit libre."""
    TOUR["numero"] += 1
    etape("sondes")
    for nom, p in PRODUITS.items():
        for s in p.sources.values():
            if not s.releve:
                continue
            try:
                with urllib.request.urlopen(s.releve, timeout=3) as r:
                    vert = 200 <= r.status < 300
            except Exception:   # noqa: BLE001 — injoignable, 4xx, 5xx : la sonde est rouge
                vert = False
            cle, avant = f"{nom}/{s.nom}", SONDES.get(f"{nom}/{s.nom}")
            SONDES[cle] = "vert" if vert else "rouge"
            if not vert and avant != "rouge":   # un signal au passage au rouge, pas à chaque relève
                journal("releve", produit=nom, source=s.nom, type="sonde-rouge")
                aiguiller(nom, "sonde-rouge", s.nom, "sonde")
    etape("etat")
    code, etats = lanceur("GET", "/etat")
    etape(f"file-etat-{code}")
    if code == 200:
        with VERROU:
            file = lire_file()
        for nom in PRODUITS:
            tete = next((s for s in file if s["produit"] == nom), None)
            if tete and libre(nom, etats):
                etape(f"lancer-{nom}")
                debut = time.monotonic()
                c, o = lanceur("POST", "/lancer", {k: tete[k] for k in ("produit", "type", "source", "reference")})
                duree = round(time.monotonic() - debut)
                if c not in (201, 403):   # occupé ou pas prêt : il reste en file, et on dit pourquoi
                    journal("relance-differee", produit=nom, code=c, duree=duree)
                if c in (201, 403):   # lancé, ou refusé pour de bon : il sort de la file
                    with VERROU:
                        f = lire_file()
                        f.remove(tete) if tete in f else None
                        ecrire_file(f)
                    journal("instancie" if c == 201 else "refus", produit=nom, type=tete["type"],
                            source=tete["source"], reference=tete["reference"], origine="file", duree=duree)
    etape("fin")


threading.Thread(target=relever, daemon=True).start()
