---
titre: La conformité, conforme par construction
resume: Trois cercles de textes, un niveau CyFun choisi par la menace, des gates qui produisent les preuves, et des angles morts nommés.
sources: skills/conformite.md, pilote/defaults.md, personas/veilleur-reglementaire.md
---
# La conformité

Conforme **par construction**, pas par déclaration.

---
## Ce que ce skill fait, et ce qu'il ne fait pas

- Il **cartographie** : quel mécanisme Foyer répond à quelle exigence, et où restent les angles morts.
- Il **ne certifie rien**. Il ne remplace ni une évaluation de conformité, ni un système de management (ISO 42001, 27001).
- Foyer fournit **la couche des contrôles**, pas le tampon.

> Le danger surveillé : *« assez conforme pour qu'on cesse de vérifier »*.

---
## Trois cercles de textes

| Cercle | Textes | Mécanisme Foyer |
|---|---|---|
| **Mondial** (volontaire) | ISO 42001, ISO 27001, NIST SSDF, OWASP LLM, SLSA/SBOM | répondre-de, security gate, boucle de craft, anneaux d'enforcement, SBOM au plancher |
| **Européen** (contraignant) | AI Act, NIS2, CRA, RGPD, DORA | supervision humaine + registre TRACE, gates, distroless, rollback testé |
| **Belge** (transposition) | loi NIS2 de 2024 (CCB), CyFun® 2025, APD | la security gate ; le niveau CyFun fixe le seuil du jalon |

---
## Le niveau CyFun, choisi par la menace

- **Défaut : Essential** dès que le produit conserve des données de ses utilisateurs ; sinon Basic.
- Ce n'est pas une obligation : un porteur seul n'est en général pas soumis à NIS2. C'est un choix **par la menace** : s'arrêter à Basic protège de l'attaque opportuniste, pas de celle qui vise les données.
- Le PO ne répond pas à « quel niveau CyFun ? » mais à « le produit garde-t-il des noms, adresses, paiements, votes ? ».
- L'abaisser sous Essential pour un tel produit se trace en **ADR**.

---
## Trois couches, portées une fois

| Couche | Porteur | Contenu |
|---|---|---|
| **Plateforme** | le déployeur | sauvegardes immuables testées, journaux hors hôte, séparation prod/test, pare-feu, accès à privilèges |
| **Application** | Foyer | MFA, moindre privilège, plan de vulnérabilités, flux de données cartographiés, chiffrement |
| **Organisation** | le porteur | politiques, analyse de risque, plan de réponse, fournisseurs, formation |

---
## Ce qu'un porteur seul ne tient pas

Ces exigences se **nomment**, elles ne se taisent pas :

| Exigence | Mesure compensatoire |
|---|---|
| Séparation des tâches | l'anneau 3 : protection de branche, CI qui rejoue tout, journaux que le porteur ne peut pas réécrire |
| Évaluation indépendante | relecture par un pair ; un tiers dès une mise sur le marché commerciale |
| Audit des fournisseurs | les attestations publiées, relues à chaque gate review, et un plan de sortie |

Une mesure compensatoire **n'efface pas** l'écart : la note reflète ce qui est en place.

---
## Les gates produisent les preuves

| Rapport | Preuve pour |
|---|---|
| SBOM (CycloneDX) | inventaire logiciel |
| Scan d'image, SCA | vulnérabilités identifiées |
| Montées de version après avis | correctifs installés |
| Détection de secrets | jamais d'identifiant dans le code |
| SAST, gates verts avant fusion | sécurité dans le cycle, changements testés |

Une preuve est **rattachée** (commit, date, version d'outil), **conservée** au-delà de la CI, et un rapport rouge **trié** prouve davantage qu'un rapport vert.

---
## L'autoévaluation en gate review

- L'outil du CCB, rempli à la première gate review, puis à chaque version publiée et au moins une fois par an.
- Deux axes par exigence : **documentation** et **mise en œuvre** ; chaque réponse porte le lien vers sa preuve.
- Seuils : chaque *key measure* et chaque catégorie à 3/5, le total à 2,5/5.
- **Chaque écart devient une story**, rattachée à sa couche.
- Le fichier rempli **ne va jamais dans un dépôt public** : c'est une carte des faiblesses.

---
## Les angles morts, nommés

1. **Provenance SLSA** : le SBOM est au plancher, l'attestation de provenance reste à faire.
2. **Notification d'incident** (CRA, NIS2) : un porteur existe désormais, la procédure manque encore.
3. **Injection de prompt** : réduite pour le pilote (*ce qui a des droits ne lit pas de texte libre*), ouverte pour un produit qui embarque un LLM.

Au-delà du plancher commun, un produit peut avoir une **cible sectorielle** : FAPI 2.0, SecNumCloud, HDS (deck suivant).
