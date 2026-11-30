"""Génère compose.produits.yml depuis produits.json : un conteneur d'agent par produit, créé arrêté.

    python generer.py <produits.json> <foyer> <etat> <sortie.yml>

Le fichier produit est du JSON, que docker compose lit comme du YAML. Il déclare aussi, pour l'API,
le montage en lecture seule de chaque dépôt et le nom des secrets de signature des sources.
"""
import json
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from config import ConfigRefusee, charger  # noqa: E402
from routage import lire_table  # noqa: E402

produits_json, foyer, etat, sortie = sys.argv[1:5]
ici = Path(__file__).resolve().parent.parent
try:
    produits = charger(Path(produits_json), lire_table(Path(foyer)))
except ConfigRefusee as e:
    sys.exit(f"cockpit : configuration refusée : {e}")
services = {"api": {"volumes": [f"{p.depot}:/produits/{p.nom}:ro" for p in produits.values()],
                    "environment": {s.variable_secret(p.nom): None
                                    for p in produits.values() for s in p.sources.values() if not s.releve}}}
for p in produits.values():
    Path(etat, "ordres", p.nom).mkdir(parents=True, exist_ok=True)
    services[f"cockpit-agent-{p.nom}"] = {
        "image": p.image, "container_name": f"cockpit-agent-{p.nom}", "profiles": ["agents"],
        "entrypoint": ["bash", "/cockpit/instance.sh"], "restart": "no",
        "security_opt": ["no-new-privileges:true"], "cap_drop": ["ALL"],
        "labels": {"foyer.cockpit.produit": p.nom},
        "volumes": [f"{p.depot}:/workspace", f"{etat}/ordres/{p.nom}:/ordre:ro",
                    f"{ici}/instance:/cockpit:ro", f"{foyer}:/foyer:ro"],
        "environment": {"FOYER_PRODUIT": p.nom, "FOYER_DEPOT": "/foyer", "AGENT_HARNAIS": p.harnais,
                        "TTYD_USER": None, "TTYD_PASS": None, "CLAUDE_CODE_OAUTH_TOKEN": None},
        "networks": ["instances", "sortie"],
    }
# La console : chaque dépôt à son chemin d'hôte (un worktree git pointe vers son dépôt principal par
# un chemin absolu, monté lui aussi), plus COCKPIT_CONSOLE_PROJETS, le dossier où naissent les
# nouveaux projets « à côté de Foyer ». Jamais la racine, ni le dossier personnel entier.
def racine_git(depot: str) -> str | None:
    r = subprocess.run(["git", "-C", depot, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                       capture_output=True, text=True)
    return str(Path(r.stdout.strip()).parent) if r.returncode == 0 and r.stdout.strip() else None

montages: list[str] = []
for d in [foyer, racine_git(foyer), *(p.depot for p in produits.values()),
          *(racine_git(p.depot) for p in produits.values()), os.environ.get("COCKPIT_CONSOLE_PROJETS")]:
    if not d:
        continue
    d = str(Path(d).resolve())
    if d in ("/", "/home", "/root", str(Path.home().resolve())) or d.startswith(("/mnt/", "/proc", "/sys", "/dev")):
        sys.exit(f"cockpit : la console ne monte pas {d} (racine, dossier personnel ou système)")
    if d not in montages:
        montages.append(d)
services["console"] = {"volumes": [f"{d}:{d}" for d in montages]}

Path(sortie).write_text(json.dumps({"services": services}, indent=2, ensure_ascii=False), encoding="utf-8")
print(" ".join(f"cockpit-agent-{n}" for n in produits))
