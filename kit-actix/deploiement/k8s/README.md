# Déploiement Kubernetes (simulation de Sluis)

Pourquoi ce découpage : [ADR-004](../../docs/adr/ADR-004-kubernetes-par-zone.md).

| Chemin | Rôle | Outil |
|---|---|---|
| `versions.env` | versions et empreintes épinglées (k3s, charts, images) | — |
| `k3d.yaml` | cluster de dev : un nœud k3s, HTTPS sur `127.0.0.1:8443` | k3d |
| `helm/` | valeurs des briques tierces : CloudNativePG, OpenBao (raft) | Helm |
| `zones/production/` | namespace, plafonds et quota, réseau fermé, base métier | Kustomize |
| `zones/confiance/` | namespace, plafonds et quota, réseau fermé, coffre de clés (OpenBao par Helm) | Kustomize |
| `application/base/` | Deployment, Job de migration, Service, Ingress | Kustomize |
| `application/dev/`, `application/production/` | profils | Kustomize |
| `image/Dockerfile` | image d'exécution (binaires de `construire.sh`, distroless) | Docker |

Tout monter, tout prouver, tout détruire :

```bash
bash harness/e2e-k8s.sh
```

Les secrets ne sont jamais dans ces fichiers : le gate (ou l'opérateur) pose `kit-openbao-acces`,
`kit-cles-acces`, `kit-mfa` (clé d'instance du second facteur, 32 octets en hexadécimal, tirée
une fois et gardée : la changer rend illisibles les facteurs enrôlés, ADR-009) et `kit-tls` avec
`kubectl create secret`. Ordre à la main, s'il le faut :
opérateur CNPG (Helm), `kubectl apply -k zones/confiance`, `kubectl apply -k zones/production`,
OpenBao (Helm), `coffre-serveur.sh amorcer` par `kubectl port-forward`, secrets,
`kubectl apply -k application/dev`.
