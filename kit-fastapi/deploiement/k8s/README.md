# Déploiement Kubernetes (simulation de Sluis)

Pourquoi ce découpage : [ADR-007](../../docs/adr/ADR-007-kubernetes-par-zone.md), qui reprend
l'ADR-004 de kit-actix. Mêmes zones, mêmes briques, mêmes versions que kit-actix.

| Chemin | Rôle | Outil |
|---|---|---|
| `versions.env` | versions et empreintes épinglées (k3s, charts, images) | — |
| `k3d.yaml` | cluster de dev : un nœud k3s, HTTPS sur `127.0.0.1:8444` | k3d |
| `helm/` | valeurs des briques tierces : CloudNativePG, OpenBao (raft) | Helm |
| `zones/production/` | namespace, plafonds et quota, réseau fermé, base métier | Kustomize |
| `zones/confiance/` | namespace, plafonds et quota, réseau fermé, coffre de clés (OpenBao par Helm) | Kustomize |
| `application/base/` | Deployment (uvicorn), Job de migration (deux bases), Service, Ingress | Kustomize |
| `application/dev/`, `application/production/` | profils | Kustomize |
| `image/Dockerfile` | image d'exécution (livraison de `construire.sh`, distroless Python, non-root) | Docker |
| `trivyignore.yaml` | exceptions datées du scan d'image (aucune à ce jour) | Trivy |

Tout monter, tout prouver, tout détruire :

```bash
bash harness/e2e-k8s.sh
```

Les secrets ne sont jamais dans ces fichiers : le gate (ou l'opérateur) pose `kit-openbao-acces`,
`kit-cles-acces`, `kit-fastapi-cles-instance` (`TODO_SECRET_KEY`, `TODO_MFA_KEY`) et `kit-tls`
avec `kubectl create secret`. Ordre à la main, s'il le faut : opérateur CNPG (Helm),
`kubectl apply -k zones/confiance`, `kubectl apply -k zones/production`, OpenBao (Helm),
`coffre-serveur.sh amorcer` par `kubectl port-forward`, secrets, `kubectl apply -k application/dev`.
L'adresse publique (`TODO_PUBLIC_URL` de `application/base`) est celle du cluster de dev ; un
profil de production la remplace.
