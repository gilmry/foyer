# Déploiement Kubernetes (simulation de Sluis)

Pourquoi ce découpage : [ADR-006](../../docs/adr/ADR-006-kubernetes-par-zone.md), qui reprend
l'ADR-004 de kit-actix et l'ADR-007 de kit-fastapi. Mêmes zones, mêmes briques, mêmes versions.

| Chemin | Rôle | Outil |
|---|---|---|
| `versions.env` | versions et empreintes épinglées (k3s, chart OpenBao, MySQL, FrankenPHP, sonde) | — |
| `k3d.yaml` | cluster de dev : un nœud k3s, HTTPS sur `127.0.0.1:8445` | k3d |
| `helm/` | valeurs d'OpenBao (raft) | Helm |
| `zones/production/` | namespace, plafonds et quota, réseau fermé, base métier (MySQL) | Kustomize |
| `zones/confiance/` | namespace, plafonds et quota, réseau fermé, coffre de clés (MySQL ; OpenBao par Helm) | Kustomize |
| `application/base/` | Deployment (FrankenPHP), Job de migration (deux bases), Service, Ingress | Kustomize |
| `application/dev/`, `application/production/` | profils | Kustomize |
| `image/Dockerfile` | image d'exécution (version construite comme `deployer.sh`, FrankenPHP, sans shell, non-root) | Docker |
| `image/Caddyfile` | le pendant de `public/.htaccess` (fichiers cachés refusés, en-têtes des fichiers statiques) | FrankenPHP |
| `trivyignore.yaml` | exceptions datées du scan d'image (aucune à ce jour) | Trivy |

Tout monter, tout prouver, tout détruire :

```bash
bash harness/e2e-k8s.sh
```

Les secrets ne sont jamais dans ces fichiers : le gate (ou l'opérateur) pose `kit-mysql-root` et
`kit-mysql-cles-root` (`MYSQL_ROOT_PASSWORD`), `kit-openbao-acces`, `kit-php-db` (`DB_*`, login de
l'application), `kit-php-db-migrations` (`DB_MIGRATIONS_*`, Job seulement), `kit-cles-acces`
(`CLES_DB_*`), `kit-php-cles-instance` (`KIT_SECRET`, `TODO_MFA_KEY`) et `kit-tls`, avec
`kubectl create secret`. Ordre à la main, s'il le faut : namespaces, secrets root,
`kubectl apply -k zones/confiance`, `kubectl apply -k zones/production`, comptes des deux bases
(`harness/e2e-k8s.sh`, fonction `monter_donnees`), OpenBao (Helm), `coffre-serveur.sh amorcer` par
`kubectl port-forward`, secrets de l'application, `kubectl apply -k application/dev`. L'adresse
publique (`KIT_PUBLIC_URL` de `application/base`) est celle du cluster de dev ; un profil de
production la remplace.
