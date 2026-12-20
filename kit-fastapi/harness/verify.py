"""Gate `verify` / `plancher` — invariants structurels (exit 0 = 🟢, ≠0 = 🔴).
Checks : G1 (pas de secret en dur), G2 (migrations réversibles + SQL portable),
H1 (pureté hexagonale : domaine/application sans infra), C1 (le code tient le contrat écrit en conception,
schémas de sécurité compris, opération servie par opération servie), P1 (projet dérivé : plus de variable du kit d'exemple),
R1 (seconde barrière du cloisonnement : chaque table à propriétaire sous politique de ligne forcée, lue dans les migrations),
D1 (dépendances épinglées et verrouillées avec empreintes), K1 (socle du kit intact)."""
from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
failures: list[str] = []


def _g1_g2_h1() -> None:
    """G1, G2, H1."""
    # --- G1 : aucun secret en clair (mot de passe non vide) dans le code versionné ---
    SECRET = re.compile(r"""(password|passwd|mot_de_passe|secret_key|secret|token|jeton)\s*=\s*['"][^'"$\n]{3,}['"]""",
                        re.IGNORECASE)
    for src in [*(ROOT / "app").rglob("*.py"), ROOT / "wsgi.py", *(ROOT / "deploiement").rglob("*.sh"),
                *(ROOT / "harness").glob("*.sh")]:
        if SECRET.search(src.read_text(encoding="utf-8")):
            failures.append(f"G1: secret potentiel en dur dans {src.relative_to(ROOT)}")
    # Aucune migration ne pose de compte : pas de compte de démonstration à mot de passe connu.
    for sql_file in (ROOT / "database").rglob("*.sql"):
        if re.search(r"INSERT\s+INTO\s+accounts", sql_file.read_text(encoding="utf-8"), re.IGNORECASE):
            failures.append(f"G1: compte posé par migration dans {sql_file.relative_to(ROOT)}")

    # --- G2 : chaque *.up.sql a son *.down.sql ; SQL portable ---
    for up in (ROOT / "database" / "migrations" / "pending").glob("*.up.sql"):
        down = up.with_name(up.name.replace(".up.sql", ".down.sql"))
        if not down.exists():
            failures.append(f"G2: migration sans réversion : {up.name}")
        sql = re.sub(r"--[^\n]*", "", up.read_text(encoding="utf-8"))
        if re.search(r"\bNOW\(\)|\bSERIAL\b|\bAUTO_INCREMENT\b", sql, re.IGNORECASE):
            failures.append(f"G2: SQL non portable (NOW()/SERIAL/AUTO_INCREMENT) dans {up.name}")

    # --- H1 : domaine + application ne dépendent d'aucune infra ---
    FORBIDDEN = ("fastapi", "pydantic", "psycopg", "sqlalchemy", "uvicorn", "starlette", "argon2", "a2wsgi",
                 "secrets", "os", "mcp", "langgraph", "langchain_core")
    for layer in ("domain", "application"):
        for py in (ROOT / "app" / layer).rglob("*.py"):
            tree = ast.parse(py.read_text(encoding="utf-8"))
            for node in ast.walk(tree):
                mods: list[str] = []
                if isinstance(node, ast.Import):
                    mods = [a.name for a in node.names]
                elif isinstance(node, ast.ImportFrom) and node.module:
                    mods = [node.module]
                for m in mods:
                    if m.split(".")[0] in FORBIDDEN:
                        failures.append(f"H1: import infra '{m}' dans couche pure {py.relative_to(ROOT)}")


# --- C1 : le code tient le contrat écrit en conception (anti-drift), avec montée en charge ---
# openapi/todos.openapi.json est écrit en conception (skills/contrat-api.md, élément 0) : il n'est
# jamais régénéré depuis le code. Pour chaque opération SERVIE, on compare sa FORME à celle du spec
# que FastAPI génère : chemin, verbe, paramètres, corps, codes, schémas cités (fermeture des $ref),
# sécurité effective. Textes et exemples ne comptent pas : le fichier porte des exemples pour la
# maquette, le code n'a pas à les répéter. Bloquant : un écart, ou une opération servie absente du
# contrat. Les opérations du contrat pas encore servies (elles se servent au fil des stories) sont
# listées dans harness/rapports/contrat/a-servir.txt ; la liste ne bloque qu'avec CONTRAT_COMPLET=1
# (avant la promotion, sur le modèle de TRACE_SEC_COMPLET).
# (La fraîcheur du client TS api.ts vs OpenAPI est vérifiée par le gate `contrat`, harness/run-contract.sh.)
VERBES = ("get", "post", "put", "patch", "delete", "head", "options")

# Clés d'annotation, ignorées partout sauf là où une clé est un NOM (propriété, chemin, code…).
_TEXTES = {"description", "summary", "title", "example", "examples", "externalDocs"}
_NOMS = {"properties", "paths", "schemas", "securitySchemes", "responses", "content",
         "patternProperties", "$defs", "definitions", "headers", "variables"}


def forme(noeud, nom_parent: str = ""):
    if isinstance(noeud, dict):
        garder = nom_parent in _NOMS
        return {k: forme(v, k) for k, v in noeud.items() if garder or k not in _TEXTES}
    if isinstance(noeud, list):
        return [forme(v) for v in noeud]
    return noeud


def ecarts(a, b, chemin: str = ""):
    """Liste des chemins JSON où le contrat (a) et le code (b) diffèrent."""
    if isinstance(a, dict) and isinstance(b, dict):
        out = []
        for k in sorted(set(a) | set(b), key=str):
            if k not in b:
                out.append(f"{chemin}/{k} : au contrat, absent du code")
            elif k not in a:
                out.append(f"{chemin}/{k} : servi par le code, absent du contrat")
            else:
                out += ecarts(a[k], b[k], f"{chemin}/{k}")
        return out
    return [] if a == b else [f"{chemin} : contrat {json.dumps(a, ensure_ascii=False)[:80]} ≠ code {json.dumps(b, ensure_ascii=False)[:80]}"]

def operations(spec: dict) -> dict[tuple[str, str], dict]:
    """(VERBE, chemin) → opération, sécurité EFFECTIVE posée (celle de l'opération, sinon la globale)."""
    globale = spec.get("security", [])
    ops = {}
    for chemin, entree in spec.get("paths", {}).items():
        for verbe, op in entree.items():
            if verbe in VERBES:
                ops[(verbe.upper(), chemin)] = {**op, "security": op.get("security", globale)}
    return ops


def refs(noeud, sortie: set[str]) -> set[str]:
    if isinstance(noeud, dict):
        r = noeud.get("$ref")
        if isinstance(r, str) and r.startswith("#/components/schemas/"):
            sortie.add(r.rsplit("/", 1)[1])
        for v in noeud.values():
            refs(v, sortie)
    elif isinstance(noeud, list):
        for v in noeud:
            refs(v, sortie)
    return sortie


def fermeture(spec: dict, depart: set[str]) -> set[str]:
    schemas, vus, pile = spec.get("components", {}).get("schemas", {}), set(), list(depart)
    while pile:
        nom = pile.pop()
        if nom in vus:
            continue
        vus.add(nom)
        pile.extend(refs(schemas.get(nom, {}), set()) - vus)
    return vus


def c1_ecarts(contrat: dict, genere: dict) -> list[str]:
    """Écarts de forme entre le contrat et le spec généré, pour chaque opération SERVIE : bloquants."""
    au_contrat, servies = operations(contrat), operations(genere)
    diff: list[str] = []
    for cle in sorted(servies):
        if cle not in au_contrat:
            diff.append(f"{cle[0]} {cle[1]} : servie par le code, absente du contrat")
            continue
        diff += ecarts(forme(au_contrat[cle], "op"), forme(servies[cle], "op"), f"/paths/{cle[1]}/{cle[0].lower()}")
    servies_communes = [cle for cle in servies if cle in au_contrat]
    cites_contrat = fermeture(contrat, refs([au_contrat[c] for c in servies_communes], set()))
    cites_code = fermeture(genere, refs(list(servies.values()), set()))
    schemas_contrat = contrat.get("components", {}).get("schemas", {})
    schemas_code = genere.get("components", {}).get("schemas", {})
    for nom in sorted(cites_contrat | cites_code):
        if nom not in schemas_code:
            diff.append(f"/schemas/{nom} : cité au contrat par une opération servie, absent du code")
        elif nom not in schemas_contrat:
            diff.append(f"/schemas/{nom} : servi par le code, absent du contrat")
        else:
            diff += ecarts(forme(schemas_contrat[nom], "schema"), forme(schemas_code[nom], "schema"), f"/schemas/{nom}")
    utilises = {n for cle in servies_communes for req in au_contrat[cle]["security"] for n in req}
    schemes_contrat = contrat.get("components", {}).get("securitySchemes", {})
    schemes_code = genere.get("components", {}).get("securitySchemes", {})
    for nom in sorted(utilises | set(schemes_code)):
        diff += ecarts(forme(schemes_contrat.get(nom, {})), forme(schemes_code.get(nom, {})), f"/securitySchemes/{nom}")
    return diff


def a_servir(contrat: dict, genere: dict) -> list[tuple[str, str, str]]:
    """(operationId, VERBE, chemin) des opérations du contrat pas encore servies, triées."""
    servies = operations(genere)
    return sorted((op.get("operationId", "?"), v, p) for (v, p), op in operations(contrat).items() if (v, p) not in servies)


def c1_complet(contrat: dict, genere: dict, complet: bool) -> list[str]:
    """Montée en charge : la liste « à servir » ne bloque qu'avec CONTRAT_COMPLET=1."""
    reste = a_servir(contrat, genere)
    if reste and complet:
        return [(f"C1: CONTRAT_COMPLET=1 et {len(reste)} opération(s) du contrat pas encore servie(s) "
                 f"(harness/rapports/contrat/a-servir.txt)")]
    return []


def c1_regles_du_contrat(contrat: dict) -> list[str]:
    """Le contrat lui-même : il décrit les deux schémas de sécurité, toute opération sur les todos
    les exige et documente le refus 401 (servie ou non), et le jeton porteur ne s'obtient que depuis
    une session (aucun identifiant dans le corps). La session partielle du second facteur
    (`preauthCookie`, ADR-003) n'ouvre que les trois opérations du second facteur, et la
    vérification du code n'accepte qu'elle."""
    sortie: list[str] = []
    schemes = contrat.get("components", {}).get("securitySchemes", {})
    if schemes.get("bearerAuth", {}).get("scheme") != "bearer" or schemes.get("sessionCookie", {}).get("in") != "cookie":
        sortie.append("C1: schémas de sécurité bearerAuth / sessionCookie absents du contrat")
    for (verbe, chemin), op in sorted(operations(contrat).items()):
        if not chemin.startswith("/api/todos"):
            continue
        requis = {nom for req in op["security"] for nom in req}
        if requis != {"bearerAuth", "sessionCookie"}:
            sortie.append(f"C1: {verbe} {chemin} n'exige pas d'identité dans le contrat")
        if "401" not in op.get("responses", {}):
            sortie.append(f"C1: {verbe} {chemin} ne documente pas le refus 401")
    for (verbe, chemin), op in sorted(operations(contrat).items()):
        if op.get("operationId") != "issueToken":
            continue
        requis = {nom for req in op.get("security", []) for nom in req}
        if requis != {"sessionCookie"} or "requestBody" in op:
            sortie.append(f"C1: {verbe} {chemin} (issueToken) doit exiger la seule session, sans identifiants "
                          "dans le corps : aucun jeton sur le seul mot de passe (foyer#46)")
    for (verbe, chemin), op in sorted(operations(contrat).items()):
        requis = {nom for req in op.get("security", []) for nom in req}
        attendu = SECOND_FACTEUR.get(op.get("operationId"))
        if attendu is None and "preauthCookie" in requis:
            sortie.append(f"C1: {verbe} {chemin} accepte la session partielle du second facteur (preauthCookie), "
                          "qui n'ouvre que les opérations du second facteur (ADR-003)")
        if attendu is not None and requis != attendu:
            sortie.append(f"C1: {verbe} {chemin} ({op.get('operationId')}) doit exiger {sorted(attendu)}, "
                          f"pas {sorted(requis)} (ADR-003)")
    return sortie


# Opérations du second facteur et identités qu'elles acceptent : le code se vérifie sur la seule
# session partielle ; l'enrôlement aussi depuis une session complète (réglage `facultatif`).
SECOND_FACTEUR = {
    "verifySecondFactor": {"preauthCookie"},
    "startSecondFactorEnrolment": {"preauthCookie", "sessionCookie"},
    "confirmSecondFactorEnrolment": {"preauthCookie", "sessionCookie"},
}


def _c1() -> None:
    """C1 sur le dépôt : compare, écrit `a-servir.txt`, contrôle le contrat."""
    spec_path = ROOT / "openapi" / "todos.openapi.json"
    if not spec_path.exists():
        failures.append("C1: openapi/todos.openapi.json absent (il s'écrit en conception, skills/contrat-api.md)")
        return
    os.environ.setdefault("TODO_SERVE_STATIC", "0")
    sys.path.insert(0, str(ROOT))
    from app.http.api import app
    contrat = json.loads(spec_path.read_text(encoding="utf-8"))
    genere = app.openapi()
    diff = c1_ecarts(contrat, genere)
    if diff:
        failures.append(f"C1: le code s'écarte du contrat openapi/todos.openapi.json ({len(diff)} écart(s)) : "
                        + " ; ".join(diff[:5])
                        + ". Corriger le code ; un changement de contrat se décide et s'écrit à la main dans le fichier.")
    # C1_RAPPORTS : un autre dossier quand l'arbre est en lecture seule (le voyant de l'atelier).
    rapport = Path(os.environ.get("C1_RAPPORTS") or ROOT / "harness" / "rapports" / "contrat") / "a-servir.txt"
    try:
        rapport.parent.mkdir(parents=True, exist_ok=True)
        rapport.write_text("".join(f"{o} {v} {p}\n" for o, v, p in a_servir(contrat, genere)), encoding="utf-8")
    except OSError as exc:
        failures.append(f"C1: {rapport} non écrit ({type(exc).__name__}) : le dossier doit être inscriptible (C1_RAPPORTS)")
    failures.extend(c1_complet(contrat, genere, os.environ.get("CONTRAT_COMPLET", "0") == "1"))
    failures.extend(c1_regles_du_contrat(contrat))


# --- D1 : dépendances épinglées, verrou à jour et porteur d'empreintes ---
def _pins(name: str) -> dict[str, str]:
    pins = {}
    for line in (ROOT / name).read_text(encoding="utf-8").splitlines():
        line = line.split("#")[0].strip()
        if not line or line.startswith("-r"):
            continue
        m = re.fullmatch(r"([A-Za-z0-9_.-]+)(?:\[[^\]]*\])?==([^\s\\]+)", line)
        if not m:
            failures.append(f"D1: dépendance non épinglée dans {name} : {line}")
            continue
        pins[m.group(1).lower().replace("_", "-")] = m.group(2)
    return pins


def _locked(name: str) -> dict[str, str]:
    text = (ROOT / name).read_text(encoding="utf-8")
    if "--hash=sha256:" not in text:
        failures.append(f"D1: {name} ne porte pas d'empreintes")
    return {m.group(1).lower().replace("_", "-"): m.group(2)
            for m in re.finditer(r"^([A-Za-z0-9_.-]+)==([^\s\\]+)", text, re.MULTILINE)}



def _d1() -> None:
    """D1."""
    for req, lock in (("requirements.txt", "requirements.lock"), ("requirements-dev.txt", "requirements-dev.lock"),
                      ("requirements-agents.txt", "requirements-agents.lock")):
        if not (ROOT / lock).exists():
            failures.append(f"D1: {lock} absent (lancer docker/verrouiller.sh)")
            continue
        locked = _locked(lock)
        wanted = _pins(req) | (_pins("requirements.txt") if req != "requirements.txt" else {})
        if req == "requirements-agents.txt":
            wanted |= _pins("requirements-dev.txt")
        for package, version in wanted.items():
            if locked.get(package) != version:
                failures.append(f"D1: {lock} désynchronisé pour {package} (lancer docker/verrouiller.sh)")
    if {"pytest", "httpx"} & set(_locked("requirements.lock")):
        failures.append("D1: une dépendance de test est entrée dans le verrou d'exécution")
    if {"mcp", "langgraph", "langchain-core"} & set(_locked("requirements.lock")):
        failures.append("D1: une dépendance de l'agent est entrée dans le verrou d'exécution (ADR-002)")


def _k1() -> None:
    """K1."""
    # --- K1 : socle du kit intact (foyer#70) : chaque fichier de socle.txt a l'empreinte de socle.sha256 ---
    if (ROOT / "socle.txt").exists():
        if not (ROOT / "socle.sha256").exists():
            failures.append("K1: socle.sha256 absent")
        else:
            attendues = {}
            for line in (ROOT / "socle.sha256").read_text(encoding="utf-8").splitlines():
                if line.strip():
                    empreinte, chemin = line.split(None, 1)
                    attendues[chemin.strip()] = empreinte
            for line in (ROOT / "socle.txt").read_text(encoding="utf-8").splitlines():
                chemin = line.strip()
                if not chemin or chemin.startswith("#"):
                    continue
                fichier = ROOT / chemin
                if chemin not in attendues:
                    failures.append(f"K1: {chemin} est dans socle.txt sans empreinte dans socle.sha256")
                elif not fichier.is_file() or hashlib.sha256(fichier.read_bytes()).hexdigest() != attendues[chemin]:
                    failures.append(f"K1: fichier du socle modifié : {chemin} (le rendre au kit, ou le sortir du socle par ADR du projet ; dans le kit : bash harness/socle.sh --regenerer)")


def _p1() -> None:
    """P1 : un projet dérivé (registre Foyer dont l'origine est écrite) ne garde aucune variable
    `TODO_*` du kit d'exemple ; inopérante dans le kit lui-même (harness/residus_kit.py)."""
    sys.path.insert(0, str(ROOT))
    from harness.residus_kit import regle_p1
    failures.extend(regle_p1(ROOT))


def _r1() -> None:
    """R1 : toute table qui porte un propriétaire est sous politique de ligne forcée, exacte, et
    protégée de TRUNCATE, d'après les migrations (ADR-004, harness/politique_de_ligne.py) ; le
    gate `integration` le vérifie sur le schéma migré."""
    sys.path.insert(0, str(ROOT))
    from harness.politique_de_ligne import constats, lire_dossier
    failures.extend(f"R1: {c}" for c in constats(lire_dossier(ROOT / "database" / "migrations" / "pending")))


def main() -> int:
    for regle in (_g1_g2_h1, _c1, _p1, _r1, _d1, _k1):
        regle()
    if failures:
        sys.stderr.write("verify: 🔴\n - " + "\n - ".join(failures) + "\n")
        return 1
    print("verify: 🟢 tous les invariants sont verts.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
