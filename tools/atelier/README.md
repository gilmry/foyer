# Atelier — exemples historiques (le mode atelier vit dans chaque kit)

*En regard du pourquoi de `../../skills/retouche-ux.md`. Le mode atelier vit désormais dans chaque kit (`kit-actix/atelier/` d'abord) ; ces exemples restent pour mémoire. Comme `../gates/`, ces fichiers sont des **exemples suffixés `.example`** : ils ne s'exécutent jamais sur ce dépôt, on les réinstancie dans un workspace de prototypage.*

| Fichier | Rôle |
|---|---|
| `docker-compose.yml.example` | front Vite et back FastAPI en hot reload, agent Claude Code dans un terminal web (ttyd), interface à deux panneaux |
| `agent.Dockerfile.example` | image de l'agent : ttyd, Claude Code, utilisateur non root |
| `ui.index.html.example` | le terminal à gauche, l'aperçu à droite |
| `CLAUDE.md.example` | les règles permanentes : architecture hexagonale du back-end et journal des intentions |
| `secrets.env.example` | les variables à chiffrer avec SOPS (jamais en clair dans le dépôt) |

## Lancer

Dans un dossier d'atelier, hors de ce dépôt :

```bash
cp docker-compose.yml.example docker-compose.yml
cp agent.Dockerfile.example   agent.Dockerfile
mkdir -p ui workspace/docs && cp ui.index.html.example ui/index.html
cp CLAUDE.md.example          workspace/CLAUDE.md
cp secrets.env.example        secrets.env        # à remplir, puis :
sops --encrypt --age <clé publique age> secrets.env > secrets.enc.env && rm secrets.env
sops exec-env secrets.enc.env 'docker compose up'
```

Le jeton n'existe en clair qu'en mémoire, le temps du lancement. Ouvrir ensuite `http://127.0.0.1:3000`.

## À vérifier avant usage

- Le jeton longue durée se crée avec `claude setup-token` et se passe par `CLAUDE_CODE_OAUTH_TOKEN` : à confirmer dans la documentation de la version de Claude Code utilisée.
- L'option `-W` de ttyd (saisie autorisée) manque aux paquets anciens : prendre alors le binaire publié par le projet ttyd.
- SOPS cherche la clé age par défaut dans `~/.config/sops/age/keys.txt`, donc **dans** le poste : la sortir de toute archive exportée.
- Le filtrage du réseau sortant de l'agent n'est pas fourni ici (il demande un proxy de sortie) : c'est le prochain durcissement.
