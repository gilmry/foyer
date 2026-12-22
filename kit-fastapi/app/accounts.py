"""Gestion des comptes en ligne de commande — `python -m app.accounts …`.

  create <courriel>           crée un compte. Le mot de passe est lu sur l'entrée standard si elle
                              n'est pas un terminal (`printf '%s' "$mdp" | python -m app.accounts
                              create a@exemple.test`) ; sinon il est TIRÉ et affiché une seule fois.
  revoke <courriel>           révoque toutes les sessions et tous les jetons de ce compte (appareil
                              perdu, jeton divulgué) ; le compte et ses todos restent.
  reset-second-factor <courriel>
                              supprime le second facteur (actif ou en attente) et les codes de
                              récupération du compte, et révoque ses sessions et jetons : la
                              prochaine connexion repart de l'enrôlement (ADR-003 §8). Pour un
                              facteur perdu, APRÈS avoir vérifié l'identité de la personne.
  adopt <courriel>            rattache à ce compte les todos sans propriétaire (créés avant la
                              migration 0002).

Protection par personne (ADR-005, `TODO_PROTECTION=par-personne`) :

  erase <courriel>            droit à l'effacement : détruit les clés de la personne (journalisé,
                              sans donnée personnelle), puis le compte et ce qui en dépend.
  protect-existing            chiffre sous la clé de leur personne les courriels (index aveugle
                              compris) et les titres clairs hérités (passage aux nouveaux
                              standards, sans arrêt ; rejouable).
  renew-keys <courriel>       compromission : nouvelle clé, courriel et titres réécrits, puis
                              anciennes clés détruites (un compte n'est jamais perdu).
  rewrap                      après rotation de la clé maîtresse : réenveloppe toutes les clés
                              sous la version courante ; donne la plus ancienne version en usage.
  replay-journal              après restauration d'une sauvegarde du coffre de clés : détruit de
                              nouveau les clés que le journal dit détruites.
  purge-journal               retire du journal les destructions dont la rétention est échue.

Sert quand l'inscription est fermée (`TODO_REGISTRATION=closed`, le réglage d'un déploiement) :
la commande passe par le même cas d'usage que la route d'inscription. Le mot de passe ne passe
jamais en argument : il se lirait dans la liste des processus et dans l'historique du shell."""
from __future__ import annotations

import secrets
import sys

from app.adapter.factory import persistence
from app.adapter.identity.argon2_password_hasher import Argon2PasswordHasher
from app.adapter.todo.real_clock import RealClock
from app.adapter.todo.uuid_generator import UuidGenerator
from app.application.identity.register_account import RegisterAccount
from app.domain.identity import rules
from app.domain.identity.exceptions import AccountValidationError, EmailAlreadyUsedError


def _ligne(email: str) -> tuple[str] | None:
    """Le compte de ce courriel, retrouvé par le dépôt (index aveugle aux nouveaux standards)."""
    personne = _personne(email)
    return (personne,) if personne else None


def create(email: str) -> int:
    drawn = sys.stdin.isatty()
    password = secrets.token_urlsafe(18) if drawn else sys.stdin.readline().rstrip("\r\n")
    with persistence() as p:
        try:
            account = RegisterAccount(p.accounts, Argon2PasswordHasher(), RealClock(), UuidGenerator(),
                                      registration_open=True).execute(email, password)
        except AccountValidationError as exc:
            sys.stderr.write("accounts create : " + " ".join(exc.errors) + "\n")
            return 1
        except EmailAlreadyUsedError:
            sys.stderr.write("accounts create : ce courriel a déjà un compte\n")
            return 1
    print(f"compte créé : {account.email}")
    if drawn:
        print(f"mot de passe (affiché cette seule fois) : {password}")
    return 0


def adopt(email: str) -> int:
    import psycopg

    from app.config import dsn
    with psycopg.connect(dsn()) as conn:
        row = _ligne(email)
        if row is None:
            sys.stderr.write("accounts adopt : compte inconnu\n")
            return 1
        # Un todo sans propriétaire est invisible à tous sous la politique de ligne (ADR-004 §4) :
        # FORCE est levé DANS cette transaction et rendu avant le COMMIT ; une erreur annule tout.
        conn.execute("ALTER TABLE todos NO FORCE ROW LEVEL SECURITY")
        count = conn.execute("UPDATE todos SET owner_id = %s WHERE owner_id IS NULL", (row[0],)).rowcount
        conn.execute("ALTER TABLE todos FORCE ROW LEVEL SECURITY")
        conn.commit()
    print(f"{count} todo(s) sans propriétaire rattaché(s) à {rules.normalize_email(email)}")
    return 0


def revoke(email: str) -> int:
    import psycopg

    from app.config import dsn
    with psycopg.connect(dsn()) as conn:
        row = _ligne(email)
        if row is None:
            sys.stderr.write("accounts revoke : compte inconnu\n")
            return 1
        count = conn.execute("DELETE FROM auth_tokens WHERE account_id = %s", (row[0],)).rowcount
        conn.commit()
    print(f"{count} session(s) ou jeton(s) révoqué(s) pour {rules.normalize_email(email)}")
    return 0


def reset_second_factor(email: str) -> int:
    import psycopg

    from app.config import dsn
    with psycopg.connect(dsn()) as conn:  # une transaction : tout ou rien
        row = _ligne(email)
        if row is None:
            sys.stderr.write("accounts reset-second-factor : compte inconnu\n")
            return 1
        factors = conn.execute("DELETE FROM second_factors WHERE account_id = %s", (row[0],)).rowcount
        conn.execute("DELETE FROM recovery_codes WHERE account_id = %s", (row[0],))
        tokens = conn.execute("DELETE FROM auth_tokens WHERE account_id = %s", (row[0],)).rowcount
        conn.commit()
    print(f"second facteur remis à zéro pour {rules.normalize_email(email)} "
          f"({factors} facteur(s), {tokens} session(s) ou jeton(s) révoqué(s))")
    return 0


def _personne(email: str) -> str | None:
    with persistence() as p:
        account = p.accounts.find_by_email(rules.normalize_email(email))
        return account.id if account else None


def erase(email: str) -> int:
    from app.application.protection.effacer_personne import EffacerPersonne
    personne = _personne(email)
    if personne is None:
        sys.stderr.write("accounts erase : compte inconnu\n")
        return 1
    with persistence() as p:
        bilan = EffacerPersonne(p.accounts, p.protecteur).execute(personne)
    print(f"compte effacé ({bilan['keysDestroyed']} clé(s) détruite(s))")
    return 0


def protect_existing() -> int:
    import psycopg

    from app.application.protection.proteger_existant import ProtegerExistant
    from app.config import dsn
    with psycopg.connect(dsn()) as conn:
        personnes = [r[0] for r in conn.execute("SELECT id FROM accounts ORDER BY id").fetchall()]
    with persistence() as p:
        bilan = ProtegerExistant(p.todos, p.accounts).execute(personnes)
    print(f"{bilan.personnes} personne(s), {bilan.courriels} courriel(s) et {bilan.titres} titre(s) protégé(s)")
    return 0


def renew_keys(email: str) -> int:
    from app.application.protection.renouveler_cles import RenouvelerCles
    personne = _personne(email)
    if personne is None:
        sys.stderr.write("accounts renew-keys : compte inconnu\n")
        return 1
    with persistence() as p:
        n = RenouvelerCles(p.todos, p.accounts).execute(personne)
    print(f"clé renouvelée, courriel et {n} titre(s) réécrits, anciennes clés détruites")
    return 0


def rewrap() -> int:
    from app.adapter.factory import chiffreur, protection
    from app.application.protection.reenvelopper_cles import ReenvelopperCles
    with protection() as protecteur:
        bilan = ReenvelopperCles(chiffreur(), protecteur.coffre).execute()
    print(f"{bilan.cles} clé(s), {bilan.reenveloppees} réenveloppée(s), "
          f"versions en usage : {bilan.version_min}..{bilan.version_max}")
    return 0


def replay_journal() -> int:
    from app.adapter.factory import protection
    from app.application.protection.rejouer_journal import RejouerJournal
    with protection() as protecteur:
        n = RejouerJournal(protecteur.coffre).execute()
    print(f"{n} destruction(s) du journal rejouée(s)")
    return 0


def purge_journal() -> int:
    from app.adapter.factory import protection
    with protection() as protecteur:
        purger = getattr(protecteur.coffre, "purger_journal", None)
        n = purger() if purger else 0
    print(f"{n} entrée(s) échue(s) retirée(s) du journal")
    return 0


def main(argv: list[str]) -> int:
    if len(argv) == 3 and argv[1] == "create":
        return create(argv[2])
    if len(argv) == 3 and argv[1] == "revoke":
        return revoke(argv[2])
    if len(argv) == 3 and argv[1] == "adopt":
        return adopt(argv[2])
    if len(argv) == 3 and argv[1] == "reset-second-factor":
        return reset_second_factor(argv[2])
    if len(argv) == 3 and argv[1] == "erase":
        return erase(argv[2])
    if len(argv) == 3 and argv[1] == "renew-keys":
        return renew_keys(argv[2])
    sans_argument = {"protect-existing": protect_existing, "rewrap": rewrap,
                     "replay-journal": replay_journal, "purge-journal": purge_journal}
    if len(argv) == 2 and argv[1] in sans_argument:
        return sans_argument[argv[1]]()
    sys.stderr.write("usage : python -m app.accounts create <courriel> | revoke <courriel> | adopt <courriel>"
                     " | reset-second-factor <courriel> | erase <courriel> | renew-keys <courriel>"
                     " | protect-existing | rewrap | replay-journal | purge-journal\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
