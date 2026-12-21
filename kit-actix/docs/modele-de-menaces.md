# Modèle de menaces du kit — kit-actix

Ce que le kit promet en sécurité **avant** qu'un projet y ajoute son domaine, écrit à partir de ses
décisions (`docs/adr/ADR-002-protection-par-personne.md`, en-tête de `src/http/auth.rs` pour
l'identité, `docs/adr/ADR-009-second-facteur.md` pour le second facteur) et de l'enveloppe HTTP (`src/http/mod.rs`). Chaque exigence porte un identifiant
`SEC-Kxx` ; le test qui la prouve le cite, et le gate `trace-sec` rejoue le lien
(`bash harness/run-trace-sec.sh`). Même forme que `kit-fastapi/docs/modele-de-menaces.md` ; les
numéros ne se correspondent pas d'un kit à l'autre.

**Numérotation.** `SEC-Kxx` est réservé au kit. Un projet numérote les siennes `SEC-` suivi de
trois chiffres, dans `docs/conception/04-architecture.md` : les deux séries ne se croisent pas, et le
gate lit les deux fichiers.

**Ce qui est menacé.** Les comptes (courriel, mot de passe), les sessions et jetons, les données de
chaque compte, qu'aucun autre compte ne doit lire ni modifier, et, aux nouveaux standards, les clés
par personne. **Qui menace.** Un appelant sans compte ; un titulaire de compte qui vise les données
d'un autre ; celui qui obtient une copie de la base ou d'une sauvegarde ; un fournisseur d'identité
ou un coffre de clés indisponible.

## Socle : identité

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K01 | Un mot de passe n'est conservé que haché (Argon2id), jamais en clair | vol de la base | `src/http/auth.rs`, en-tête |
| SEC-K02 | Un jeton est opaque ; seule son empreinte est conservée | vol de la base, rejeu | `src/http/auth.rs`, en-tête |
| SEC-K03 | Un jeton se révoque tout de suite à la déconnexion | jeton volé encore valide | `src/http/auth.rs` |
| SEC-K04 | Une session ne vaut pas jeton porteur, et inversement ; un jeton porteur ne s'obtient que depuis une session | détournement d'un cookie en accès d'API | `src/http/auth.rs`, en-tête |
| SEC-K05 | Compte inconnu et mauvais mot de passe : même réponse, même travail de hachage | énumération des comptes | `src/http/auth.rs` |
| SEC-K06 | Cinq échecs pour un courriel verrouillent le compte, pour une durée qui double puis plafonne ; un courriel inconnu se verrouille de la même façon | recherche du mot de passe, énumération par le verrou | `src/domain/identity.rs` |
| SEC-K07 | Bornes avant tout travail : une valeur démesurée est refusée sans hachage ni accès à la base | déni de service par le hachage | `src/domain/identity.rs` |
| SEC-K08 | Une erreur de validation ne répète jamais le mot de passe reçu | fuite du secret par la réponse ou le journal | `src/domain/identity.rs` |
| SEC-K09 | Une identité déléguée (OIDC) ne prend jamais un compte interne existant ; l'échange de code est lié à son vérificateur PKCE | prise de compte par un fournisseur tiers, code intercepté | `src/adapter/oidc.rs` |
| SEC-K24 | Un jeton porteur ne s'obtient que depuis une session complète de moins de cinq minutes ; le secret du second facteur n'est conservé que chiffré (AES-256-GCM sous la clé d'instance `TODO_MFA_KEY`, le compte en donnée associée, rotation par `TODO_MFA_KEY_ANCIENNES`) | cookie volé changé en accès d'API durable, secret TOTP lu dans une copie de la base (CWE-613, CWE-312) | ADR-009 |
| SEC-K25 | Un code TOTP (RFC 6238, ±1 pas) ne sert qu'une fois : un pas accepté n'est plus accepté, même par une vérification simultanée ; un code de récupération (dix, conservés en HMAC) ne sert qu'une fois | rejeu d'un code observé (CWE-294) | ADR-009 |
| SEC-K26 | Connexion en deux temps, second facteur exigé par défaut (`TODO_SECOND_FACTEUR`) : le mot de passe seul n'ouvre qu'une session partielle, sur son propre cookie, qui ne sert qu'à la vérification ou à l'enrôlement ; les codes faux comptent dans le même verrou que les mots de passe faux, que seule une authentification complète remet à zéro | mot de passe deviné ou volé suffisant, recherche du code (CWE-308, CWE-307) | ADR-009 |

## Socle : cloisonnement

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K10 | Un objet a toujours un propriétaire ; chaque compte ne liste que les siens, et l'objet d'autrui est introuvable comme un identifiant inexistant | lecture ou modification des données d'autrui | `src/domain/mod.rs`, port `TodoRepository` |
| SEC-K11 | Un identifiant impossible (octet NUL, démesuré) est introuvable sans atteindre la persistance | erreur de la base déclenchable par l'appelant | `src/application/mod.rs` |
| SEC-K23 | Seconde barrière en base : toute table à propriétaire est sous politique de ligne **forcée**, unique et exacte (lecture et écriture au propriétaire déclaré pour la transaction par l'unité de travail des dépôts), `TRUNCATE` y est refusé, le login n'a pas `BYPASSRLS` ; une requête qui oublie le filtre ne voit et ne touche que les lignes de l'appelant (gate `integration` sur le schéma migré, règle R1 de `verify` sur les migrations). Même exigence que la K39 de kit-fastapi | fuite ou écrasement des objets de tous par une requête sans filtre (CWE-639) | ADR-008 |

## Socle : protection par personne (nouveaux standards, ADR-002)

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K12 | Aux nouveaux standards, la base ne contient que des chiffrés, courriel compris (retrouvé par un index aveugle) | vol de la base ou d'une sauvegarde | ADR-002 §1, §11 |
| SEC-K13 | L'effacement détruit la clé de la personne : une sauvegarde prise avant devient illisible ; il se rejoue | droit à l'effacement contourné par les sauvegardes | ADR-002 §5 |
| SEC-K14 | Après compromission, les clés se renouvellent et les données se réécrivent ; après rotation de la clé maîtresse, tout est réenveloppé et l'ancienne version n'est plus nécessaire | clé exposée encore utile, clé gardée après rotation (CWE-324) | ADR-002 §6, §7 |
| SEC-K15 | Coffre de clés injoignable : 503, jamais un champ servi en clair ni une perte silencieuse | fuite ou perte en mode dégradé | ADR-002 §3 |
| SEC-K16 | Un chiffré est lié à sa ligne et à son champ : déplacé, il ne s'ouvre pas | permutation de chiffrés entre personnes | ADR-002 §2 |
| SEC-K17 | Une donnée protégée lue sans la protection est indisponible, jamais prise pour effacée | désactivation de la protection par configuration | ADR-002 §4 |
| SEC-K18 | Une clé de données ne s'affiche jamais (`Debug` masqué) et une clé détruite n'est pas ressuscitée | fuite par le journal, effacement défait | ADR-002 §3, §5 |

## Socle : enveloppe HTTP et exploitation

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K19 | Les en-têtes de sécurité (HSTS, `nosniff`, `X-Frame-Options`, `frame-ancestors`, `Referrer-Policy`) sont posés sur toutes les réponses | inclusion en cadre, reniflage de type | `src/http/mod.rs` |
| SEC-K20 | Le SQL n'est jamais construit avec une valeur venue de l'appelant | injection SQL | `src/adapter/` |
| SEC-K21 | Aucune réponse 5xx n'est déclenchable par l'appelant ; une erreur interne rend un corps générique | fuite d'information, erreur exploitable | `src/http/mod.rs` |
| SEC-K22 | L'application se connecte par un login sans privilège : ni superutilisateur, ni `BYPASSRLS`, ni créateur de rôles | droits excessifs sur la base (CWE-732) | AGENTS.md, « Login sans privilège » |

## Démonstration : domaine Todo

Les exigences SEC-K10 et SEC-K11 sont écrites sur le domaine de démonstration. **À l'amorçage d'un
projet, le domaine Todo est retiré** : le projet reprend le schéma dans son propre modèle de
menaces, sous ses identifiants, pour chacun de ses agrégats, et retire ces deux lignes.

## Ce que ce modèle ne couvre pas

Le module de mesure (`/api/personnes`, hors contrat, désactivé par défaut), l'atelier et le
déploiement Kubernetes ont leurs propres preuves (gates `chiffrement`, `atelier`, `k8s`) ; leurs
exigences ne sont pas écrites ici.
